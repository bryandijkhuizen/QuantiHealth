import HealthKit
import WorkoutKit
import CoreLocation
import Foundation

enum HealthKitError: LocalizedError {
    case unavailable
    case alreadyExported
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Apple Health is unavailable on this device."
        case .alreadyExported: return "This workout combination was already exported."
        }
    }
}

final class HealthKitService {
    private let store = HKHealthStore()

    func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.unavailable }
        var reads = Set([
            HKObjectType.quantityType(forIdentifier: .stepCount),
            HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning),
            HKObjectType.quantityType(forIdentifier: .appleExerciseTime),
            HKObjectType.quantityType(forIdentifier: .flightsClimbed),
            HKObjectType.quantityType(forIdentifier: .distanceCycling),
            HKObjectType.quantityType(forIdentifier: .activeEnergyBurned),
            HKObjectType.quantityType(forIdentifier: .basalEnergyBurned),
            HKObjectType.quantityType(forIdentifier: .dietaryEnergyConsumed),
            HKObjectType.quantityType(forIdentifier: .dietaryWater),
            HKObjectType.quantityType(forIdentifier: .dietaryCarbohydrates),
            HKObjectType.quantityType(forIdentifier: .dietaryProtein),
            HKObjectType.quantityType(forIdentifier: .dietaryFatTotal),
            HKObjectType.quantityType(forIdentifier: .heartRate),
            HKObjectType.quantityType(forIdentifier: .runningSpeed),
            HKObjectType.quantityType(forIdentifier: .runningPower),
            HKObjectType.quantityType(forIdentifier: .runningStrideLength),
            HKObjectType.quantityType(forIdentifier: .runningGroundContactTime),
            HKObjectType.quantityType(forIdentifier: .runningVerticalOscillation),
            HKObjectType.quantityType(forIdentifier: .distanceSwimming),
            HKObjectType.quantityType(forIdentifier: .swimmingStrokeCount),
            HKObjectType.quantityType(forIdentifier: .vo2Max),
            HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN),
            HKObjectType.quantityType(forIdentifier: .restingHeartRate),
            HKObjectType.quantityType(forIdentifier: .walkingHeartRateAverage),
            HKObjectType.quantityType(forIdentifier: .heartRateRecoveryOneMinute),
            HKObjectType.categoryType(forIdentifier: .highHeartRateEvent),
            HKObjectType.categoryType(forIdentifier: .lowHeartRateEvent),
            HKObjectType.categoryType(forIdentifier: .irregularHeartRhythmEvent),
            HKObjectType.quantityType(forIdentifier: .respiratoryRate),
            HKObjectType.quantityType(forIdentifier: .oxygenSaturation),
            HKObjectType.quantityType(forIdentifier: .bodyTemperature),
            HKObjectType.quantityType(forIdentifier: .appleSleepingWristTemperature),
            HKObjectType.quantityType(forIdentifier: .bodyMass),
            HKObjectType.quantityType(forIdentifier: .height),
            HKObjectType.quantityType(forIdentifier: .bodyFatPercentage),
            HKObjectType.categoryType(forIdentifier: .sleepAnalysis),
            HKObjectType.characteristicType(forIdentifier: .dateOfBirth),
            HKObjectType.characteristicType(forIdentifier: .biologicalSex),
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute(),
        ].compactMap { $0 })
        if #available(iOS 17.0, *) {
            for identifier: HKQuantityTypeIdentifier in [.cyclingPower, .cyclingCadence, .cyclingSpeed] {
                if let type = HKObjectType.quantityType(forIdentifier: identifier) { reads.insert(type) }
            }
        }
        // The watch's HKLiveWorkoutDataSource only records what Quantivita may write, so
        // every metric a run/ride/walk can produce is listed (running dynamics, cycling).
        var shares: Set<HKSampleType> = Set([
            HKObjectType.workoutType(), HKSeriesType.workoutRoute(),
            HKObjectType.quantityType(forIdentifier: .activeEnergyBurned),
            HKObjectType.quantityType(forIdentifier: .basalEnergyBurned),
            HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning),
            HKObjectType.quantityType(forIdentifier: .distanceCycling),
            HKObjectType.quantityType(forIdentifier: .distanceSwimming),
            HKObjectType.quantityType(forIdentifier: .heartRate),
            HKObjectType.quantityType(forIdentifier: .stepCount),
            HKObjectType.quantityType(forIdentifier: .runningSpeed),
            HKObjectType.quantityType(forIdentifier: .runningPower),
            HKObjectType.quantityType(forIdentifier: .runningStrideLength),
            HKObjectType.quantityType(forIdentifier: .runningGroundContactTime),
            HKObjectType.quantityType(forIdentifier: .runningVerticalOscillation),
        ].compactMap { $0 })
        for identifier: HKQuantityTypeIdentifier in [.cyclingPower, .cyclingCadence, .cyclingSpeed] {
            if let type = HKObjectType.quantityType(forIdentifier: identifier) { shares.insert(type) }
        }
        try await store.requestAuthorization(toShare: shares, read: reads)
    }

    func stopObserving(_ query: HKObserverQuery) {
        store.stop(query)
    }

    /// Background-capable workout observer for HealthWorkoutSync (which also triggers
    /// Strava enrichment via AppModel's refresh). `onChange` receives HealthKit's completion handler and must
    /// call it once the change is uploaded or its upload is scheduled — HealthKit only stops
    /// redelivering (with backoff) after that. Register at launch (also background launches)
    /// before the app finishes launching, or background deliveries are dropped.
    @discardableResult
    func observeWorkoutsInBackground(onChange: @escaping (_ completion: @escaping () -> Void, _ error: Error?) -> Void) -> HKObserverQuery {
        let query = HKObserverQuery(sampleType: .workoutType(), predicate: nil) { _, completionHandler, error in
            onChange(completionHandler, error)
        }
        store.execute(query)
        return query
    }

    /// Asks HealthKit to wake the app as soon as a workout is saved (Watch, iPhone, Zwift…).
    /// Needs the com.apple.developer.healthkit.background-delivery entitlement.
    func enableWorkoutBackgroundDelivery() async throws {
        try await store.enableBackgroundDelivery(for: .workoutType(), frequency: .immediate)
    }

    struct WorkoutChanges {
        var added: [HKWorkout]
        var deletedIds: [String]
        var anchor: HKQueryAnchor?
    }

    /// New/updated and deleted workouts since `anchor` (nil = everything matching `since`).
    /// `limit` bounds one pass so a background wake finishes in time; call again with the
    /// returned anchor while it returns a full page.
    func workoutChanges(after anchor: HKQueryAnchor?, since: Date, limit: Int) async throws -> WorkoutChanges {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKAnchoredObjectQuery(
                type: .workoutType(), predicate: HKQuery.predicateForSamples(withStart: since, end: nil),
                anchor: anchor, limit: limit
            ) { _, samples, deleted, newAnchor, error in
                if let error { continuation.resume(throwing: error); return }
                continuation.resume(returning: WorkoutChanges(
                    added: (samples as? [HKWorkout]) ?? [],
                    deletedIds: (deleted ?? []).map(\.uuid.uuidString),
                    anchor: newAnchor
                ))
            }
            store.execute(query)
        }
    }

    /// The HealthKit workouts with these UUIDs (unknown or deleted ones are left out).
    func workouts(withIds ids: [String]) async throws -> [HKWorkout] {
        let uuids = Set(ids.compactMap(UUID.init(uuidString:)))
        guard !uuids.isEmpty else { return [] }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: .workoutType(), predicate: HKQuery.predicateForObjects(with: uuids),
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            ) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }
    }

    /// Preliminary log row for a workout the Quantivita Watch app just saved, built from the
    /// summary it sends over WatchConnectivity. Same id as the HKWorkout (its UUID), so the
    /// full row from HealthKit sync later replaces it on the server instead of duplicating it.
    static func watchFinishedWorkout(_ event: WatchFinishedWorkoutEvent) -> Workout {
        let type = HKWorkoutActivityType(rawValue: event.activityTypeRaw) ?? .other
        var workout = Workout(
            id: event.hkWorkoutUUID, title: event.title ?? type.displayName,
            startTime: event.start, durationMinutes: event.durationSeconds / 60,
            energyKcal: event.energyKcal, totalEnergyKcal: event.energyKcal,
            distanceMeters: event.distanceMeters,
            averageHeartRate: event.averageHeartRate ?? 0, maxHeartRate: event.maxHeartRate ?? 0,
            typeCode: type.quantivitaCode, sourceName: "Quantivita Watch",
            sourceBundleIdentifier: "com.bryandijkh.quantivita.watchkitapp"
        )
        workout.elapsedDurationMinutes = event.end.timeIntervalSince(event.start) / 60
        workout.importedVia = "watch-direct"
        workout.provider = "com.bryandijkh.quantivita.watchkitapp"
        workout.externalWorkoutId = event.externalId
        workout.distanceAvailable = event.distanceMeters > 0
        workout.energyAvailable = event.energyKcal > 0
        return workout
    }

    func load(days: Int? = 30) async throws -> (HealthSummary, [Workout]) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: .now)
        async let steps = cumulative(.stepCount, unit: .count(), start: start)
        async let active = cumulative(.activeEnergyBurned, unit: .kilocalorie(), start: start)
        async let basal = cumulative(.basalEnergyBurned, unit: .kilocalorie(), start: start)
        async let dietaryEnergy = cumulative(.dietaryEnergyConsumed, unit: .kilocalorie(), start: start)
        async let water = cumulative(.dietaryWater, unit: .literUnit(with: .milli), start: start)
        async let carbs = cumulative(.dietaryCarbohydrates, unit: .gram(), start: start)
        async let protein = cumulative(.dietaryProtein, unit: .gram(), start: start)
        async let fat = cumulative(.dietaryFatTotal, unit: .gram(), start: start)
        async let hrv = latest(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli))
        async let rhr = latest(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()))
        async let respiratory = latest(.respiratoryRate, unit: HKUnit.count().unitDivided(by: .minute()))
        async let oxygen = latest(.oxygenSaturation, unit: .percent())
        async let bodyTemperature = latest(.bodyTemperature, unit: .degreeCelsius())
        async let wristTemperature = latest(.appleSleepingWristTemperature, unit: .degreeCelsius())
        async let bodyMass = latest(.bodyMass, unit: .gramUnit(with: .kilo))
        async let height = latest(.height, unit: .meterUnit(with: .centi))
        async let bodyFat = latest(.bodyFatPercentage, unit: .percent())
        async let sleep = sleepSummary(since: calendar.date(byAdding: .day, value: -1, to: start)!)
        async let workouts = workoutHistory(since: days.flatMap {
            calendar.date(byAdding: .day, value: -$0, to: .now)
        } ?? .distantPast)

        let profile = profileSummary()
        var summary = await HealthSummary(
            sleepMinutes: sleep.total,
            sleepREMMinutes: sleep.rem,
            sleepCoreMinutes: sleep.core,
            sleepDeepMinutes: sleep.deep,
            sleepAwakeMinutes: sleep.awake,
            sleepInBedMinutes: sleep.inBed,
            hrvMs: hrv, restingHeartBpm: rhr,
            respiratoryRate: respiratory, oxygenSaturation: oxygen * 100,
            activeEnergyKcal: active, basalEnergyKcal: basal,
            dietaryEnergyKcal: dietaryEnergy, dietaryWaterMl: water,
            dietaryCarbohydratesG: carbs, dietaryProteinG: protein, dietaryFatG: fat,
            steps: steps, bodyTemperatureC: bodyTemperature,
            wristTemperatureC: wristTemperature, bodyMassKg: bodyMass,
            heightCm: height, bodyFatPercent: bodyFat * 100,
            birthYear: profile.year, birthMonth: profile.month, birthDay: profile.day,
            biologicalSex: profile.sex
        )
        summary.oxygenSaturation = min(summary.oxygenSaturation, 100)
        summary.day = DailyHealthRows.dayKey(start, calendar: calendar)
        summary.vo2MaxSamples = await vo2MaxHistory(since: days.flatMap {
            calendar.date(byAdding: .day, value: -$0, to: .now)
        } ?? .distantPast)
        return await (summary, workouts)
    }

    private func profileSummary() -> (year: Int, month: Int, day: Int, sex: Int) {
        let birth = try? store.dateOfBirthComponents()
        let sex = (try? store.biologicalSex().biologicalSex.rawValue) ?? 0
        return (birth?.year ?? 0, birth?.month ?? 0, birth?.day ?? 0, sex)
    }

    func exportMergedWorkout(_ workouts: [Workout]) async throws {
        guard workouts.count >= 2,
              let start = workouts.map(\.startTime).min() else { return }
        let sourceIds = workouts.map(\.id).sorted().joined(separator: ",")
        if await mergedWorkoutExists(sourceIds: sourceIds) { throw HealthKitError.alreadyExported }
        let end = workouts.map { $0.startTime.addingTimeInterval($0.effectiveDurationMinutes * 60) }.max() ?? start
        let energy = workouts.reduce(0) { $0 + $1.effectiveEnergyKcal }
        let distance = workouts.reduce(0) { $0 + $1.distanceMeters }
        let activityType = mergedActivityType(workouts)
        let sourceWorkouts = try await healthKitWorkouts(ids: WorkoutFidelity.sourceUUIDs(for: workouts))
        let routeLocations = try await sourceRouteLocations(sourceWorkouts)
        let seriesSamples = await copiedSeriesSamples(from: sourceWorkouts)
        let sourceNames = Set(workouts.compactMap(\.sourceName)).sorted().joined(separator: ", ")
        let sourceBundles = Set(workouts.compactMap(\.sourceBundleIdentifier)).sorted().joined(separator: ",")
        var metadata: [String: Any] = [
            HKMetadataKeyIndoorWorkout: false,
            "com.bryandijkh.quantivita.mergedWorkoutIds": sourceIds,
            "com.bryandijkh.quantivita.sourceNames": sourceNames,
            "com.bryandijkh.quantivita.sourceBundles": sourceBundles,
        ]
        // Carry the ambient/weather temperature (and humidity) from the source workouts.
        metadata.merge(weatherMetadata(from: sourceWorkouts)) { current, _ in current }

        // Build with HKWorkoutBuilder (not the deprecated HKWorkout initializer) so the
        // GPS route attaches and shows a map, and pause the idle gaps between source
        // workouts so "Workout Time" is the active duration, not the multi-day span.
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        try await builder.beginCollection(at: start)
        try await builder.addMetadata(metadata)
        let samples = mergedQuantitySamples(
            activityType: activityType, start: start, end: end,
            energyKcal: energy, distanceMeters: distance,
            averageHeartRate: WorkoutFidelity.weightedAverageHeartRate(for: workouts), series: seriesSamples
        )
        if !samples.isEmpty { try await builder.addSamples(samples) }
        let pauseEvents = WorkoutFidelity.pausedGaps(for: workouts).flatMap { gap in
            [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: gap.start, end: gap.start), metadata: nil),
             HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: gap.end, end: gap.end), metadata: nil)]
        }
        if !pauseEvents.isEmpty { try await builder.addWorkoutEvents(pauseEvents) }
        try await builder.endCollection(at: end)
        guard let merged = try await builder.finishWorkout() else { throw HealthKitError.unavailable }

        if !routeLocations.isEmpty {
            try await writeRoute(routeLocations, to: merged)
        }
    }

    /// Combined GPS route of the selected workouts, sorted and de-duplicated.
    func routeLocations(for workouts: [Workout]) async -> [CLLocation] {
        guard let sources = try? await healthKitWorkouts(ids: WorkoutFidelity.sourceUUIDs(for: workouts)),
              let locations = try? await sourceRouteLocations(sources) else { return [] }
        return locations
    }

    /// Combined GPS route of the selected workouts, for the Merge Lab map preview.
    func routeCoordinates(for workouts: [Workout]) async -> [CLLocationCoordinate2D] {
        await routeLocations(for: workouts).map(\.coordinate)
    }

    /// A single outdoor workout's GPS route, fetched only when asked — dec11 handoff part 4:
    /// "route-data cachen voor snelle weergave in de log; de kaart pas renderen als het
    /// scherm open is". Nil (not empty) when there's no route to show, so the detail screen
    /// can tell "no GPS for this workout" apart from "still loading" without an extra flag.
    func route(for workout: Workout) async -> [CLLocationCoordinate2D]? {
        guard workout.hasRoute else { return nil }
        let coordinates = await routeCoordinates(for: [workout])
        return coordinates.isEmpty ? nil : coordinates
    }

    /// Copies the real heart-rate series from each source workout so the merged
    /// workout keeps the full data, not just an average.
    private func copiedSeriesSamples(from workouts: [HKWorkout]) async -> [HKQuantitySample] {
        guard let heartRate = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return [] }
        var result: [HKQuantitySample] = []
        for workout in workouts {
            result += await copiedSamples(of: heartRate, matching: HKQuery.predicateForObjects(from: workout))
        }
        return result
    }

    /// First available ambient weather temperature/humidity across the source workouts.
    private func weatherMetadata(from workouts: [HKWorkout]) -> [String: Any] {
        var result: [String: Any] = [:]
        for workout in workouts {
            if result[HKMetadataKeyWeatherTemperature] == nil,
               let temperature = workout.metadata?[HKMetadataKeyWeatherTemperature] {
                result[HKMetadataKeyWeatherTemperature] = temperature
            }
            if result[HKMetadataKeyWeatherHumidity] == nil,
               let humidity = workout.metadata?[HKMetadataKeyWeatherHumidity] {
                result[HKMetadataKeyWeatherHumidity] = humidity
            }
        }
        return result
    }

    private func copiedSamples(of type: HKQuantityType, matching predicate: NSPredicate) async -> [HKQuantitySample] {
        await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                let copies = (samples as? [HKQuantitySample] ?? []).map { sample in
                    HKQuantitySample(
                        type: type, quantity: sample.quantity, start: sample.startDate, end: sample.endDate,
                        metadata: ["com.bryandijkh.quantivita.mergedSample": true]
                    )
                }
                continuation.resume(returning: copies)
            }
            store.execute(query)
        }
    }

    private func mergedActivityType(_ workouts: [Workout]) -> HKWorkoutActivityType {
        let grouped = Dictionary(grouping: workouts.filter { $0.typeCode > 0 }, by: \.typeCode)
        guard let raw = grouped.max(by: { $0.value.count < $1.value.count })?.key else { return .mixedCardio }
        return HKWorkoutActivityType.quantivitaActivity(for: raw)
    }

    private func mergedWorkoutExists(sourceIds: String) async -> Bool {
        await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForObjects(withMetadataKey: "com.bryandijkh.quantivita.mergedWorkoutIds", allowedValues: [sourceIds])
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: 1, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: !(samples?.isEmpty ?? true))
            }
            store.execute(query)
        }
    }

    /// Finds the Quantivita-owned HKWorkout already saved for a live-recorded workout's
    /// externalId, if any. Feeds LiveWorkoutLink's create-vs-update decision, and lets
    /// deleting a workout in Quantivita (deleteTrainingWorkout) remove the matching
    /// HKWorkout too — never an arbitrary one, only a workout carrying Quantivita's own
    /// HKMetadataKeyWorkoutBrandName.
    func existingLiveWorkout(externalId: String) async -> HKWorkout? {
        await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [externalId])
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: 1, sortDescriptors: nil) { _, samples, _ in
                guard let workout = samples?.first as? HKWorkout,
                      workout.metadata?[HKMetadataKeyWorkoutBrandName] as? String == "Quantivita" else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: workout)
            }
            store.execute(query)
        }
    }

    /// Deletes an HKWorkout. Callers must confirm it's one of ours first (e.g. via
    /// existingLiveWorkout) — this never touches a workout from another source.
    func deleteLiveWorkout(_ workout: HKWorkout) async throws {
        try await store.delete(workout)
    }

    // MARK: - Day rows for the server

    /// Everything the day rows are built from, read from `start` on. Throws when Apple
    /// Health refuses a read (for example while the phone is locked), so the caller sends
    /// nothing rather than rows with holes that would replace good values on the server.
    func dayRowInput(since start: Date, calendar: Calendar = .current) async throws -> DayRowInput {
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        let totals: [(DayRowField, HKQuantityTypeIdentifier, HKUnit)] = [
            (.steps, .stepCount, .count()), (.activeEnergyKcal, .activeEnergyBurned, .kilocalorie()),
            (.basalEnergyKcal, .basalEnergyBurned, .kilocalorie()), (.dietaryEnergyKcal, .dietaryEnergyConsumed, .kilocalorie()),
            (.dietaryWaterMl, .dietaryWater, .literUnit(with: .milli)), (.dietaryCarbohydratesG, .dietaryCarbohydrates, .gram()),
            (.dietaryProteinG, .dietaryProtein, .gram()), (.dietaryFatG, .dietaryFatTotal, .gram()),
        ]
        let samples: [(DayRowField, HKQuantityTypeIdentifier, HKUnit)] = [
            (.hrvMs, .heartRateVariabilitySDNN, .secondUnit(with: .milli)), (.restingHeartBpm, .restingHeartRate, perMinute),
            (.respiratoryRate, .respiratoryRate, perMinute), (.oxygenSaturation, .oxygenSaturation, .percent()),
            (.bodyTemperatureC, .bodyTemperature, .degreeCelsius()), (.wristTemperatureC, .appleSleepingWristTemperature, .degreeCelsius()),
            (.bodyMassKg, .bodyMass, .gramUnit(with: .kilo)), (.vo2Max, .vo2Max, HKUnit(from: "ml/kg*min")),
        ]
        var input = DayRowInput()
        try await withThrowingTaskGroup(of: (DayRowField, [Date: Double]).self) { group in
            for (field, identifier, unit) in totals {
                group.addTask { (field, try await self.dailySums(identifier, unit: unit, since: start, calendar: calendar)) }
            }
            for try await (field, values) in group { input.totals[field] = values }
        }
        try await withThrowingTaskGroup(of: (DayRowField, [DatedValue]).self) { group in
            for (field, identifier, unit) in samples {
                group.addTask {
                    let found = try await self.quantitySamples(identifier, since: start)
                    return (field, found.map { sample in
                        var value = sample.quantity.doubleValue(for: unit)
                        if field == .oxygenSaturation { value = min(value * 100, 100) }
                        // The wrist temperature sample spans the night; it belongs to the morning.
                        return DatedValue(date: field == .wristTemperatureC ? sample.endDate : sample.startDate, value: value)
                    })
                }
            }
            for try await (field, values) in group { input.samples[field] = values }
        }
        // One day earlier, so the night that ends on the first day is complete.
        input.sleep = try await sleepIntervals(since: calendar.date(byAdding: .day, value: -1, to: start) ?? start)
        return input
    }

    /// Nothing recorded is an empty result, not a failure.
    private static func isNoData(_ error: Error) -> Bool {
        (error as? HKError)?.code == .errorNoData
    }

    private func dailySums(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, since start: Date, calendar: Calendar) async throws -> [Date: Double] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [:] }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: type, quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: nil),
                options: .cumulativeSum, anchorDate: calendar.startOfDay(for: .now),
                intervalComponents: DateComponents(day: 1)
            )
            query.initialResultsHandler = { _, collection, error in
                if let error, !Self.isNoData(error) { continuation.resume(throwing: error); return }
                var sums: [Date: Double] = [:]
                // statistics() holds only the days with data, so a start in the far past is fine.
                for statistics in collection?.statistics() ?? [] {
                    if let value = statistics.sumQuantity()?.doubleValue(for: unit), value.isFinite, value > 0 {
                        sums[statistics.startDate] = value
                    }
                }
                continuation.resume(returning: sums)
            }
            store.execute(query)
        }
    }

    private func quantitySamples(_ identifier: HKQuantityTypeIdentifier, since start: Date) async throws -> [HKQuantitySample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: start, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error, !Self.isNoData(error) { continuation.resume(throwing: error); return }
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            store.execute(query)
        }
    }

    private func sleepIntervals(since start: Date) async throws -> [SleepInterval] {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: start, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error, !Self.isNoData(error) { continuation.resume(throwing: error); return }
                continuation.resume(returning: ((samples as? [HKCategorySample]) ?? []).compactMap { sample in
                    Self.sleepStage(sample.value).map { SleepInterval(stage: $0, start: sample.startDate, end: sample.endDate) }
                })
            }
            store.execute(query)
        }
    }

    /// One total per calendar day (steps, active energy, food, water) for detail screens.
    func dailyTotals(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, since: Date, calendar: Calendar = .current) async -> [BiomarkerSample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        let start = calendar.startOfDay(for: since)
        let end = Date()
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: end),
                options: .cumulativeSum,
                anchorDate: start,
                intervalComponents: DateComponents(day: 1)
            )
            query.initialResultsHandler = { _, collection, _ in
                var rows: [BiomarkerSample] = []
                collection?.enumerateStatistics(from: start, to: end) { statistics, _ in
                    guard let value = statistics.sumQuantity()?.doubleValue(for: unit), value.isFinite, value > 0 else { return }
                    rows.append(BiomarkerSample(date: statistics.startDate, value: value))
                }
                continuation.resume(returning: rows)
            }
            store.execute(query)
        }
    }

    /// Today's total for one cumulative type, for Today's activity cards.
    func todayTotal(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, calendar: Calendar = .current) async -> Double {
        await cumulative(identifier, unit: unit, start: calendar.startOfDay(for: .now))
    }

    private func cumulative(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, start: Date, end: Date? = nil) async -> Double {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return 0 }
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type, quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: end),
                options: .cumulativeSum
            ) { _, result, _ in continuation.resume(returning: result?.sumQuantity()?.doubleValue(for: unit) ?? 0) }
            store.execute(query)
        }
    }

    private func latest(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return 0 }
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { _, samples, _ in
                continuation.resume(returning: (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit) ?? 0)
            }
            store.execute(query)
        }
    }

    /// Which typed body measurements differ from what Apple Health last gave, and so need saving.
    /// A value of zero or less means "not filled in" and is never saved.
    static func typedMeasurements(
        bodyMassKg: Double?, heightCm: Double?, bodyFatPercent: Double?, current: HealthSummary
    ) -> [(HKQuantityTypeIdentifier, HKUnit, Double)] {
        var result: [(HKQuantityTypeIdentifier, HKUnit, Double)] = []
        if let kg = bodyMassKg, kg > 0, abs(kg - current.bodyMassKg) >= 0.05 { result.append((.bodyMass, .gramUnit(with: .kilo), kg)) }
        if let cm = heightCm, cm > 0, abs(cm - current.heightCm) >= 0.5 { result.append((.height, .meterUnit(with: .centi), cm)) }
        if let fat = bodyFatPercent, fat > 0, abs(fat - current.bodyFatPercent) >= 0.05 { result.append((.bodyFatPercentage, .percent(), fat / 100)) }
        return result
    }

    /// Saves measurements the user typed as Apple Health samples dated now, so they count as
    /// real measurements: they reach the weight history, the server and the other Vita apps.
    /// Without this the next Health refresh would replace a typed value with the older sample.
    /// Returns false when Apple Health refused (for example because writing is not allowed).
    func saveTypedMeasurements(_ measurements: [(HKQuantityTypeIdentifier, HKUnit, Double)], at date: Date = .now) async -> Bool {
        guard HKHealthStore.isHealthDataAvailable(), !measurements.isEmpty else { return measurements.isEmpty }
        let samples = measurements.compactMap { identifier, unit, value in
            HKQuantityType.quantityType(forIdentifier: identifier).map {
                HKQuantitySample(type: $0, quantity: HKQuantity(unit: unit, doubleValue: value), start: date, end: date)
            }
        }
        do {
            try await store.requestAuthorization(toShare: Set(samples.map(\.sampleType)), read: [])
            try await store.save(samples)
            return true
        } catch { return false }
    }

    func weightHistory(since: Date) async -> [WeightSample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .bodyMass) else { return [] }
        let samples: [HKQuantitySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            store.execute(query)
        }
        return samples.map { WeightSample(date: $0.startDate, kg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo))) }
    }

    /// Same pattern as weightHistory, generalized for the Trends screen's HRV/resting
    /// heart rate sparklines, which (unlike weight) had no history query before Fase 6.
    private func biomarkerHistory(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, since: Date, datedByEnd: Bool = false) async -> [BiomarkerSample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        let samples: [HKQuantitySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            store.execute(query)
        }
        return samples.map { BiomarkerSample(date: datedByEnd ? $0.endDate : $0.startDate, value: $0.quantity.doubleValue(for: unit)) }
    }

    func hrvHistory(since: Date) async -> [BiomarkerSample] {
        await biomarkerHistory(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), since: since)
    }

    func restingHeartHistory(since: Date) async -> [BiomarkerSample] {
        await biomarkerHistory(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), since: since)
    }

    func respiratoryRateHistory(since: Date) async -> [BiomarkerSample] {
        await biomarkerHistory(.respiratoryRate, unit: HKUnit.count().unitDivided(by: .minute()), since: since)
    }

    /// Percent (0–100), matching HealthSummary.oxygenSaturation.
    func oxygenSaturationHistory(since: Date) async -> [BiomarkerSample] {
        await biomarkerHistory(.oxygenSaturation, unit: .percent(), since: since).map { BiomarkerSample(date: $0.date, value: min($0.value * 100, 100)) }
    }

    func wristTemperatureHistory(since: Date) async -> [BiomarkerSample] {
        // The sample spans the night, so it is dated by its end: the morning, like sleep
        // and like the day rows sent to the server.
        await biomarkerHistory(.appleSleepingWristTemperature, unit: .degreeCelsius(), since: since, datedByEnd: true)
    }

    /// Minutes asleep per night, dated by the day the night ends (the morning), using the
    /// same one-session-per-night rules as `summarizeSleep`.
    func sleepNightHistory(since: Date, calendar: Calendar = .current) async -> [BiomarkerSample] {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKCategorySample]) ?? [])
            }
            store.execute(query)
        }
        return Self.sleepNights(samples, calendar: calendar)
    }

    /// Nights with stages, bed and wake times for the sleep screen (SleepMath rules).
    func sleepNightDetails(since: Date, calendar: Calendar = .current) async -> [SleepNight] {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return [] }
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKCategorySample]) ?? [])
            }
            store.execute(query)
        }
        let intervals = samples.compactMap { sample -> SleepInterval? in
            guard let stage = Self.sleepStage(sample.value) else { return nil }
            return SleepInterval(stage: stage, start: sample.startDate, end: sample.endDate)
        }
        return SleepMath.nights(from: intervals, calendar: calendar)
    }

    static func sleepStage(_ value: Int) -> SleepStage? {
        switch value {
        case HKCategoryValueSleepAnalysis.asleepREM.rawValue: return .rem
        case HKCategoryValueSleepAnalysis.asleepCore.rawValue: return .core
        case HKCategoryValueSleepAnalysis.asleepDeep.rawValue: return .deep
        case HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue: return .unspecified
        case HKCategoryValueSleepAnalysis.awake.rawValue: return .awake
        case HKCategoryValueSleepAnalysis.inBed.rawValue: return .inBed
        default: return nil
        }
    }

    /// Groups sleep samples into nights. A sample belongs to the morning of its end date
    /// when it ends before 18:00, otherwise to the next morning (an evening nap before bed
    /// still counts towards that night).
    static func sleepNights(_ samples: [HKCategorySample], calendar: Calendar = .current) -> [BiomarkerSample] {
        let grouped = Dictionary(grouping: samples) { sample -> Date in
            let day = calendar.startOfDay(for: sample.endDate)
            let hour = calendar.component(.hour, from: sample.endDate)
            return hour < 18 ? day : (calendar.date(byAdding: .day, value: 1, to: day) ?? day)
        }
        return grouped.compactMap { day, nightSamples in
            let total = summarizeSleep(nightSamples).total
            return total > 0 ? BiomarkerSample(date: day, value: total) : nil
        }.sorted { $0.date < $1.date }
    }

    private func sleepSummary(since: Date) async -> (total: Double, rem: Double, core: Double, deep: Double, awake: Double, inBed: Double) {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return (0, 0, 0, 0, 0, 0) }
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: Self.summarizeSleep((samples as? [HKCategorySample]) ?? []))
            }
            store.execute(query)
        }
    }

    /// Collapses the queried samples into the single most-recent sleep session.
    /// The query window spans roughly the last 34 hours, so it can contain the tail
    /// of the previous night plus last night. Summing both inflated the reported
    /// duration (e.g. ~16h); restricting to one session reports only last night.
    static func summarizeSleep(_ samples: [HKCategorySample]) -> (total: Double, rem: Double, core: Double, deep: Double, awake: Double, inBed: Double) {
        var rem: [(Date, Date)] = [], core: [(Date, Date)] = [], deep: [(Date, Date)] = []
        var unspecified: [(Date, Date)] = [], awake: [(Date, Date)] = [], inBed: [(Date, Date)] = []
        for sample in samples {
            let interval = (sample.startDate, sample.endDate)
            switch sample.value {
            case HKCategoryValueSleepAnalysis.asleepREM.rawValue: rem.append(interval)
            case HKCategoryValueSleepAnalysis.asleepCore.rawValue: core.append(interval)
            case HKCategoryValueSleepAnalysis.asleepDeep.rawValue: deep.append(interval)
            case HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue: unspecified.append(interval)
            case HKCategoryValueSleepAnalysis.awake.rawValue: awake.append(interval)
            case HKCategoryValueSleepAnalysis.inBed.rawValue: inBed.append(interval)
            default: break
            }
        }
        let asleep = rem + core + deep + unspecified
        guard let session = mostRecentSleepSession(asleep: asleep, inBed: inBed) else {
            return (0, 0, 0, 0, 0, 0)
        }
        func clip(_ intervals: [(Date, Date)]) -> [(Date, Date)] {
            intervals.compactMap { interval in
                let start = max(interval.0, session.0)
                let end = min(interval.1, session.1)
                return start < end ? (start, end) : nil
            }
        }
        return (
            unionMinutes(clip(asleep)), unionMinutes(clip(rem)), unionMinutes(clip(core)),
            unionMinutes(clip(deep)), unionMinutes(clip(awake)), unionMinutes(clip(inBed))
        )
    }

    /// Groups in-bed/asleep intervals into sessions separated by a wake gap and
    /// returns the bounds of the latest one (last night's main sleep).
    static func mostRecentSleepSession(asleep: [(Date, Date)], inBed: [(Date, Date)]) -> (Date, Date)? {
        let intervals = (asleep + inBed).sorted { $0.0 < $1.0 }
        guard let first = intervals.first else { return nil }
        let gap: TimeInterval = 90 * 60 // a break longer than 90 minutes starts a new session
        var sessions: [(start: Date, end: Date)] = [(first.0, first.1)]
        for interval in intervals.dropFirst() {
            if interval.0.timeIntervalSince(sessions[sessions.count - 1].end) <= gap {
                sessions[sessions.count - 1].end = max(sessions[sessions.count - 1].end, interval.1)
            } else {
                sessions.append((interval.0, interval.1))
            }
        }
        // Sessions are chronological and non-overlapping, so the last is the most recent.
        return sessions.last.map { ($0.start, $0.end) }
    }

    static func unionMinutes(_ intervals: [(Date, Date)]) -> Double {
        let sorted = intervals.sorted { $0.0 < $1.0 }
        guard var current = sorted.first else { return 0 }
        var seconds = 0.0
        for interval in sorted.dropFirst() {
            if interval.0 <= current.1 { current.1 = max(current.1, interval.1) }
            else { seconds += current.1.timeIntervalSince(current.0); current = interval }
        }
        return (seconds + current.1.timeIntervalSince(current.0)) / 60
    }

    /// Light workout list for long histories (training load): duration, energy, distance and
    /// heart rate from the workout's own statistics, without routes or telemetry queries.
    func workoutSummaries(since: Date) async -> [Workout] {
        let healthKitWorkouts: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }
        let heartRateType = HKQuantityType(.heartRate)
        let bpm = HKUnit.count().unitDivided(by: .minute())
        return healthKitWorkouts.map { workout in
            let heartRate = workout.statistics(for: heartRateType)
            let source = workout.sourceRevision.source
            let energy = workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0
            return Workout(
                id: workout.uuid.uuidString, title: workout.workoutActivityType.displayName,
                startTime: workout.startDate, durationMinutes: workout.duration / 60,
                energyKcal: energy, totalEnergyKcal: energy,
                distanceMeters: workout.totalDistance?.doubleValue(for: .meter()) ?? 0,
                averageHeartRate: heartRate?.averageQuantity()?.doubleValue(for: bpm) ?? 0,
                maxHeartRate: heartRate?.maximumQuantity()?.doubleValue(for: bpm) ?? 0,
                typeCode: workout.workoutActivityType.quantivitaCode,
                sourceName: source.name, sourceBundleIdentifier: source.bundleIdentifier
            )
        }
    }

    private func workoutHistory(since: Date) async -> [Workout] {
        let healthKitWorkouts: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }
        return await detailedWorkouts(healthKitWorkouts)
    }

    /// Full log representation of HealthKit workouts (heart rate, route, splits, telemetry) —
    /// shared by the 30-day load and HealthWorkoutSync's incremental anchored uploads, so a
    /// workout uploaded from the background observer is the same row a full sync would send.
    func detailedWorkouts(_ healthKitWorkouts: [HKWorkout]) async -> [Workout] {
        var result: [Workout] = []
        for workout in healthKitWorkouts {
            async let heartRate = heartRateMetrics(for: workout)
            async let locations = routeLocations(for: workout)
            let metrics = await heartRate
            let route = (try? await locations) ?? []
            let source = workout.sourceRevision.source
            result.append(Workout(
                id: workout.uuid.uuidString, title: workout.workoutActivityType.displayName,
                startTime: workout.startDate, durationMinutes: workout.duration / 60,
                energyKcal: workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0,
                totalEnergyKcal: workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()) ?? 0,
                distanceMeters: workout.totalDistance?.doubleValue(for: .meter()) ?? 0,
                elevationGainMeters: WorkoutFidelity.elevationGain(route, recordedAscent: (workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())),
                averageHeartRate: metrics.average, maxHeartRate: metrics.maximum,
                typeCode: workout.workoutActivityType.quantivitaCode, hasRoute: !route.isEmpty,
                sourceName: source.name, sourceBundleIdentifier: source.bundleIdentifier
            ))
            let index = result.count - 1
            result[index].elapsedDurationMinutes = workout.endDate.timeIntervalSince(workout.startDate) / 60
            result[index].importedVia = "healthkit"
            // HealthKit identifies the writer; an upstream provider is not guessed.
            result[index].provider = source.bundleIdentifier
            result[index].externalWorkoutId = (workout.metadata?[HKMetadataKeyExternalUUID] as? String)
                ?? (workout.metadata?[HKMetadataKeySyncIdentifier] as? String)
            result[index].distanceAvailable = workout.totalDistance != nil
            result[index].energyAvailable = workout.totalEnergyBurned != nil
            if workout.workoutActivityType == .cycling, #available(iOS 17.0, *) {
                let power = HKQuantityType.quantityType(forIdentifier: .cyclingPower)!
                let cadence = HKQuantityType.quantityType(forIdentifier: .cyclingCadence)!
                let rpm = HKUnit.count().unitDivided(by: .minute())
                result[index].avgPowerWatts = workout.statistics(for: power)?.averageQuantity()?.doubleValue(for: .watt())
                result[index].maxPowerWatts = workout.statistics(for: power)?.maximumQuantity()?.doubleValue(for: .watt())
                result[index].avgCadenceRpm = workout.statistics(for: cadence)?.averageQuantity()?.doubleValue(for: rpm)
                result[index].maxCadenceRpm = workout.statistics(for: cadence)?.maximumQuantity()?.doubleValue(for: rpm)
            }
            // Strength JSON uploads need measured heart-rate samples and the actual end,
            // just like the existing running/cycling telemetry export. Walking (2) and
            // hiking (8) added for the outdoor-activity detail screen's pace/HR chart and
            // splits (dec11 handoff part 4) — they were missing kilometerSplits/heartRateSamples
            // entirely before this, same gap running/cycling already had covered.
            if [1, 2, 3, 4, 5, 6, 8, 18].contains(workout.workoutActivityType.quantivitaCode) {
                var telemetry = await trainingTelemetry(for: workout)
                telemetry.kilometerSplits = Self.routeSplits(route, events: workout.workoutEvents ?? [])
                if !telemetry.kilometerSplits.isEmpty { telemetry.splitMethod = "gps-distance-active-time" }
                let points = WorkoutFidelity.routePoints(route, start: workout.startDate)
                telemetry.routePoints = points.isEmpty ? nil : points
                telemetry.indoorWorkout = workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool
                result[result.count - 1].telemetry = telemetry
                result[result.count - 1].normalizedPowerWatts = telemetry.normalizedPowerWatts
            }
        }
        return result
    }

    private func trainingTelemetry(for workout: HKWorkout) async -> WorkoutTelemetry {
        var result = WorkoutTelemetry()
        result.appleWorkoutActivities = Self.exportWorkoutActivities(workout.workoutActivities)
        result.workoutEndTime = workout.endDate.ISO8601Format()
        if #available(iOS 17.0, *) {
            do {
                if let plan = try await workout.workoutPlan {
                    result.appleWorkoutPlan = Self.exportWorkoutPlan(plan)
                    result.appleWorkoutPlanStatus = result.appleWorkoutPlan == nil ? "notCustom" : "available"
                } else { result.appleWorkoutPlanStatus = "noPlan" }
            } catch { result.appleWorkoutPlanStatus = "readFailed" }
        } else { result.appleWorkoutPlanStatus = "unsupportedOS" }
        let heart = await trainingSamples(.heartRate, for: workout)
        let speed = await trainingSamples(.runningSpeed, for: workout)
        // Keep evenly spaced real observations, including both endpoints. No GPS is exported.
        func bounded(_ samples: [HKQuantitySample]) -> [HKQuantitySample] {
            guard samples.count > 240 else { return samples }
            return (0..<240).map { samples[$0 * (samples.count - 1) / 239] }
        }
        if workout.workoutActivityType == .cycling, #available(iOS 17.0, *) {
            let power = await trainingSamples(.cyclingPower, for: workout)
            let cadence = await trainingSamples(.cyclingCadence, for: workout)
            let allPower: [WorkoutTelemetry.CyclingSample] = power.map { .init(time: $0.startDate.ISO8601Format(), endTime: $0.endDate.ISO8601Format(), value: $0.quantity.doubleValue(for: .watt())) }
            if !(workout.workoutEvents ?? []).contains(where: { $0.type == .pause || $0.type == .motionPaused }) {
                result.normalizedPowerWatts = Self.normalizedCyclingPower(allPower, start: workout.startDate, end: workout.endDate)
            }
            result.powerSamples = bounded(power).map { .init(time: $0.startDate.ISO8601Format(), endTime: $0.endDate.ISO8601Format(), value: $0.quantity.doubleValue(for: .watt())) }
            result.cadenceSamples = bounded(cadence).map { .init(time: $0.startDate.ISO8601Format(), endTime: $0.endDate.ISO8601Format(), value: $0.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))) }
        }
        result.heartRateSamples = bounded(heart).filter { $0.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())) > 0 }.map {
            .init(time: $0.startDate.ISO8601Format(), bpm: $0.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), endTime: $0.endDate.ISO8601Format())
        }
        result.speedSamples = bounded(speed).map {
            .init(time: $0.startDate.ISO8601Format(), metersPerSecond: $0.quantity.doubleValue(for: .meter().unitDivided(by: .second())))
        }
        result.workoutEvents = (workout.workoutEvents ?? []).compactMap { event in
            let name: String
            switch event.type {
            case .pause: name = "pause"
            case .resume: name = "resume"
            case .lap: name = "lap"
            case .segment: name = "segment"
            case .marker: name = "marker"
            case .motionPaused: name = "motionPaused"
            case .motionResumed: name = "motionResumed"
            default: return nil
            }
            return .init(type: name, startTime: event.dateInterval.start.ISO8601Format(), endTime: event.dateInterval.end.ISO8601Format(), metadata: Self.intervalMetadata(event.metadata))
        }
        func average(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) -> Double? {
            guard let type = HKQuantityType.quantityType(forIdentifier: identifier),
                  let value = workout.statistics(for: type)?.averageQuantity()?.doubleValue(for: unit),
                  value.isFinite, value > 0 else { return nil }
            return value
        }
        func maximum(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) -> Double? {
            guard let type = HKQuantityType.quantityType(forIdentifier: identifier),
                  let value = workout.statistics(for: type)?.maximumQuantity()?.doubleValue(for: unit),
                  value.isFinite, value > 0 else { return nil }
            return value
        }
        func total(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) -> Double? {
            guard let type = HKQuantityType.quantityType(forIdentifier: identifier),
                  let value = workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: unit),
                  value.isFinite, value > 0 else { return nil }
            return value
        }
        let metersPerSecond = HKUnit.meter().unitDivided(by: .second())
        result.runningSpeedMetersPerSecond = average(.runningSpeed, unit: metersPerSecond)
        result.maxRunningSpeedMetersPerSecond = maximum(.runningSpeed, unit: metersPerSecond)
        result.maxRunningPowerWatts = maximum(.runningPower, unit: .watt())
        if workout.workoutActivityType == .running {
            let power = bounded(await trainingSamples(.runningPower, for: workout))
            if !power.isEmpty {
                result.runningPowerSamples = power.map { .init(time: $0.startDate.ISO8601Format(), endTime: $0.endDate.ISO8601Format(), value: $0.quantity.doubleValue(for: .watt())) }
            }
        }
        if workout.workoutActivityType == .swimming {
            let strokes = await trainingSamples(.swimmingStrokeCount, for: workout)
                .map { (start: $0.startDate, count: $0.quantity.doubleValue(for: .count())) }
            let strokeTotal = strokes.reduce(0) { $0 + $1.count }
            result.swimmingDistanceMeters = total(.distanceSwimming, unit: .meter())
            result.swimmingStrokeCount = total(.swimmingStrokeCount, unit: .count()) ?? (strokeTotal > 0 ? strokeTotal : nil)
            result.swimmingLocationType = Self.swimmingLocationType(workout.metadata)
            result.swimmingLapLengthMeters = (workout.metadata?[HKMetadataKeyLapLength] as? HKQuantity)
                .map { $0.doubleValue(for: .meter()) }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let laps = Self.swimLaps(events: workout.workoutEvents ?? [], strokes: strokes)
            if !laps.isEmpty { result.swimLaps = laps }
        }
        result.runningPowerWatts = average(.runningPower, unit: .watt())
        result.runningStrideLengthMeters = average(.runningStrideLength, unit: .meter())
        result.runningGroundContactTimeMilliseconds = average(.runningGroundContactTime, unit: .secondUnit(with: .milli))
        result.runningVerticalOscillationMeters = average(.runningVerticalOscillation, unit: .meter())
        if let type = HKQuantityType.quantityType(forIdentifier: .stepCount), workout.duration > 0 {
            // Apple rarely attaches step samples to a workout, so a walk, hike or run falls back
            // to the steps Health counted during the workout (deduplicated across iPhone and Watch).
            var steps = workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: .count()) ?? 0
            if steps <= 0, [1, 2, 8].contains(workout.workoutActivityType.quantivitaCode) {
                steps = await cumulative(.stepCount, unit: .count(), start: workout.startDate, end: workout.endDate)
            }
            if steps > 0 { result.cadenceStepsPerMinute = steps / (workout.duration / 60) }
        }
        return result
    }

    /// NP requires complete, contiguous one-second power records; sparse HealthKit exports stay unknown.
    static func normalizedCyclingPower(_ samples: [WorkoutTelemetry.CyclingSample], start: Date, end: Date) -> Double? {
        let formatter = ISO8601DateFormatter()
        let rows = samples.sorted { $0.time < $1.time }
        guard rows.count >= 30, abs(end.timeIntervalSince(start) - Double(rows.count)) < 1 else { return nil }
        var expected = start
        var values: [Double] = []
        for row in rows {
            guard row.value.isFinite, row.value >= 0,
                  let time = formatter.date(from: row.time), let stop = formatter.date(from: row.endTime),
                  abs(time.timeIntervalSince(expected)) < 0.1,
                  abs(stop.timeIntervalSince(time) - 1) < 0.1 else { return nil }
            values.append(row.value); expected = stop
        }
        guard abs(expected.timeIntervalSince(end)) < 0.1 else { return nil }
        var rolling = values.prefix(30).reduce(0, +)
        var fourthPowers = pow(rolling / 30, 4)
        if values.count > 30 {
            for index in 30..<values.count {
                rolling += values[index] - values[index - 30]
                fourthPowers += pow(rolling / 30, 4)
            }
        }
        return pow(fourthPowers / Double(values.count - 29), 0.25)
    }

    static func swimmingLocationType(_ metadata: [String: Any]?) -> String? {
        switch (metadata?[HKMetadataKeySwimmingLocationType] as? NSNumber)?.intValue {
        case HKWorkoutSwimmingLocationType.pool.rawValue: return "pool"
        case HKWorkoutSwimmingLocationType.openWater.rawValue: return "openWater"
        default: return nil
        }
    }

    static func swimmingStrokeStyle(_ metadata: [String: Any]?) -> String? {
        switch (metadata?[HKMetadataKeySwimmingStrokeStyle] as? NSNumber)?.intValue {
        case 1: return "mixed"
        case 2: return "freestyle"
        case 3: return "backstroke"
        case 4: return "breaststroke"
        case 5: return "butterfly"
        case 6: return "kickboard"
        default: return nil
        }
    }

    /// One row per lap event (a pool length on Apple Watch) with its stroke style and the
    /// strokes whose sample started inside it. Nothing is estimated: a lap without stroke
    /// samples keeps strokeCount nil.
    static func swimLaps(events: [HKWorkoutEvent], strokes: [(start: Date, count: Double)]) -> [WorkoutTelemetry.SwimLap] {
        events.filter { $0.type == .lap && $0.dateInterval.duration > 0 }
            .sorted { $0.dateInterval.start < $1.dateInterval.start }
            .map { event in
                let interval = event.dateInterval
                let inside = strokes.filter { $0.start >= interval.start && $0.start < interval.end }
                return .init(startTime: interval.start.ISO8601Format(), endTime: interval.end.ISO8601Format(),
                             durationSeconds: interval.duration,
                             strokeStyle: swimmingStrokeStyle(event.metadata),
                             strokeCount: inside.isEmpty ? nil : inside.reduce(0) { $0 + $1.count })
            }
    }

    static func intervalMetadata(_ metadata: [String: Any]?) -> [String: String]? {
        var values: [String: String] = [:]
        for (key, value) in metadata ?? [:] {
            guard ["interval", "segment", "lap", "step", "purpose", "marker", "activity"].contains(where: key.lowercased().contains) else { continue }
            if value is String || value is NSNumber || value is HKQuantity {
                values[key] = String(describing: value)
            }
        }
        return values.isEmpty ? nil : values
    }

    static func exportWorkoutActivities(_ activities: [HKWorkoutActivity]) -> [WorkoutTelemetry.Activity] {
        let distanceType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning)
        return activities.compactMap { activity in
            guard let end = activity.endDate, end > activity.startDate,
                  activity.duration.isFinite, activity.duration > 0 else { return nil }
            let meters = distanceType.flatMap { activity.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter()) }
            return .init(id: activity.uuid.uuidString, startTime: activity.startDate.ISO8601Format(),
                         endTime: end.ISO8601Format(), durationSeconds: activity.duration,
                         activityTypeRaw: activity.workoutConfiguration.activityType.rawValue,
                         distanceMeters: meters.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                         metadata: intervalMetadata(activity.metadata))
        }.sorted { $0.startTime < $1.startTime }
    }

    @available(iOS 17.0, *)
    static func exportWorkoutPlan(_ plan: WorkoutKit.WorkoutPlan) -> AppleWorkoutPlan? {
        guard case let .custom(custom) = plan.workout, custom.activity == .running else { return nil }
        func step(_ input: WorkoutKit.WorkoutStep, purpose: String) -> AppleWorkoutPlan.Step {
            var output = AppleWorkoutPlan.Step(purpose: purpose)
            switch input.goal {
            case let .time(value, unit):
                let seconds = Measurement(value: value, unit: unit).converted(to: .seconds).value
                if seconds.isFinite && seconds > 0 { output.targetSeconds = seconds }
            case let .distance(value, unit):
                let meters = Measurement(value: value, unit: unit).converted(to: .meters).value
                if meters.isFinite && meters > 0 { output.targetDistanceMeters = meters }
            case let .energy(value, unit):
                let kcal = Measurement(value: value, unit: unit).converted(to: .kilocalories).value
                if kcal.isFinite && kcal > 0 { output.targetEnergyKcal = kcal }
            default: break
            }
            return output
        }
        return AppleWorkoutPlan(
            id: plan.id.uuidString,
            blocks: custom.blocks.filter { $0.iterations > 0 && !$0.steps.isEmpty }.map { block in
                .init(iterations: block.iterations, steps: block.steps.map {
                    step($0.step, purpose: $0.purpose == .work ? "work" : "recovery")
                })
            },
            warmup: custom.warmup.map { step($0, purpose: "warmup") },
            cooldown: custom.cooldown.map { step($0, purpose: "cooldown") }
        )
    }

    private func vo2MaxHistory(since: Date) async -> [VO2MaxSample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: .vo2Max) else { return [] }
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil),
                                      limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, _ in
                let unit = HKUnit(from: "ml/kg*min")
                let values = (samples as? [HKQuantitySample] ?? []).compactMap { sample -> VO2MaxSample? in
                    let value = sample.quantity.doubleValue(for: unit)
                    guard value.isFinite, value > 0 else { return nil }
                    return .init(time: sample.startDate, millilitersPerKilogramPerMinute: value)
                }
                continuation.resume(returning: values)
            }
            store.execute(query)
        }
    }

    /// GPS-derived complete kilometers only. Sparse routes are omitted, never bridged.
    /// Boundary times are interpolated between actual neighboring GPS observations.
    static func routeSplits(_ route: [CLLocation], events: [HKWorkoutEvent]) -> [WorkoutTelemetry.Split] {
        let points = route.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 30 }
        guard points.count > 1 else { return [] }
        let pauses = events.filter { [.pause, .resume, .motionPaused, .motionResumed].contains($0.type) }
            .sorted { $0.dateInterval.start < $1.dateInterval.start }
        var paused = false
        var eventIndex = 0
        var distance = 0.0
        var seconds = 0.0
        var splits: [WorkoutTelemetry.Split] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let dt = b.timestamp.timeIntervalSince(a.timestamp)
            guard dt > 0, dt <= 30 else { return [] }
            while eventIndex < pauses.count, pauses[eventIndex].dateInterval.start <= a.timestamp {
                paused = pauses[eventIndex].type == .pause || pauses[eventIndex].type == .motionPaused
                eventIndex += 1
            }
            // A boundary crossing a pause cannot provide a reliable active split.
            if eventIndex < pauses.count, pauses[eventIndex].dateInterval.start < b.timestamp { return [] }
            if paused { continue }
            var meters = b.distance(from: a)
            guard meters.isFinite, meters / dt <= 15 else { return [] }
            var duration = dt
            while distance + meters >= 1000 {
                let fraction = (1000 - distance) / meters
                let elapsed = duration * fraction
                splits.append(.init(distanceMeters: 1000, durationSeconds: seconds + elapsed))
                meters -= 1000 - distance
                duration -= elapsed
                distance = 0
                seconds = 0
            }
            distance += meters
            seconds += duration
        }
        return splits
    }

    private func trainingSamples(_ identifier: HKQuantityTypeIdentifier, for workout: HKWorkout) async -> [HKQuantitySample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForObjects(from: workout), limit: HKObjectQueryNoLimit,
                                      sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample] ?? []).filter {
                    ($0.metadata?["com.bryandijkh.quantivita.syntheticAverageHeartRate"] as? Bool) != true
                })
            }
            store.execute(query)
        }
    }

    private func heartRateMetrics(for workout: HKWorkout) async -> (average: Double, maximum: Double) {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return (0, 0) }
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type, quantitySamplePredicate: HKQuery.predicateForObjects(from: workout),
                options: [.discreteAverage, .discreteMax]
            ) { _, statistics, _ in
                let unit = HKUnit.count().unitDivided(by: .minute())
                continuation.resume(returning: (
                    statistics?.averageQuantity()?.doubleValue(for: unit) ?? 0,
                    statistics?.maximumQuantity()?.doubleValue(for: unit) ?? 0
                ))
            }
            store.execute(query)
        }
    }

    private func healthKitWorkouts(ids: [UUID]) async throws -> [HKWorkout] {
        var result: [HKWorkout] = []
        for id in ids {
            let workout: HKWorkout? = try await withCheckedThrowingContinuation { continuation in
                let query = HKSampleQuery(
                    sampleType: .workoutType(), predicate: HKQuery.predicateForObject(with: id),
                    limit: 1, sortDescriptors: nil
                ) { _, samples, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: samples?.first as? HKWorkout) }
                }
                store.execute(query)
            }
            if let workout { result.append(workout) }
        }
        return result
    }

    private func sourceRouteLocations(_ workouts: [HKWorkout]) async throws -> [CLLocation] {
        var locations: [CLLocation] = []
        for workout in workouts {
            locations.append(contentsOf: try await routeLocations(for: workout))
        }
        return WorkoutFidelity.deduplicatedLocations(locations)
    }

    private func routeLocations(for workout: HKWorkout) async throws -> [CLLocation] {
        let routes: [HKWorkoutRoute] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObjects(from: workout),
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            ) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: (samples as? [HKWorkoutRoute]) ?? []) }
            }
            store.execute(query)
        }
        var collected: [CLLocation] = []
        for route in routes {
            collected.append(contentsOf: try await locations(for: route))
        }
        return WorkoutFidelity.deduplicatedLocations(collected)
    }

    private func locations(for route: HKWorkoutRoute) async throws -> [CLLocation] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[CLLocation], Error>) in
            var locations: [CLLocation] = []
            let query = HKWorkoutRouteQuery(route: route) { _, chunk, done, error in
                if let chunk { locations.append(contentsOf: chunk) }
                if let error { continuation.resume(throwing: error) }
                else if done { continuation.resume(returning: locations) }
            }
            store.execute(query)
        }
    }

    /// Quantity samples added to the merged workout: total energy and distance over the
    /// span, plus the real heart-rate series (with a synthesized average only as fallback).
    private func mergedQuantitySamples(
        activityType: HKWorkoutActivityType, start: Date, end: Date,
        energyKcal: Double, distanceMeters: Double, averageHeartRate: Double, series: [HKQuantitySample]
    ) -> [HKSample] {
        var samples: [HKSample] = []
        let metadata: [String: Any] = ["com.bryandijkh.quantivita.mergedSample": true]
        if energyKcal > 0, let type = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            samples.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: energyKcal), start: start, end: end, metadata: metadata))
        }
        if distanceMeters > 0, let type = distanceType(for: activityType) {
            samples.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: .meter(), doubleValue: distanceMeters), start: start, end: end, metadata: metadata))
        }
        samples.append(contentsOf: series)
        let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate)
        let hasCopiedHeartRate = series.contains { $0.quantityType == heartRateType }
        if !hasCopiedHeartRate, averageHeartRate > 0, let type = heartRateType {
            var heartMetadata = metadata
            heartMetadata["com.bryandijkh.quantivita.syntheticAverageHeartRate"] = true
            samples.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: HKUnit.count().unitDivided(by: .minute()), doubleValue: averageHeartRate), start: start, end: end, metadata: heartMetadata))
        }
        return samples
    }

    private func distanceType(for activityType: HKWorkoutActivityType) -> HKQuantityType? {
        switch activityType {
        case .cycling: return HKQuantityType.quantityType(forIdentifier: .distanceCycling)
        case .swimming: return HKQuantityType.quantityType(forIdentifier: .distanceSwimming)
        default: return HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning)
        }
    }

    /// Saves a just-recorded outdoor activity (ActiveOutdoorSession) as a real HKWorkout
    /// with its GPS route attached — same HKWorkoutBuilder + HKWorkoutRouteBuilder pattern
    /// as exportMergedWorkout above, for a single live-recorded session instead of merging
    /// existing ones. No energy/heart-rate samples: this iPhone-only recording path has no
    /// sensor for either (dec11 handoff part 4's known scope cuts).
    func saveOutdoorWorkout(activityType: HKWorkoutActivityType, start: Date, end: Date, locations: [CLLocation], distanceMeters: Double) async throws -> HKWorkout {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        configuration.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        try await builder.beginCollection(at: start)
        if distanceMeters > 0, let type = distanceType(for: activityType) {
            let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: .meter(), doubleValue: distanceMeters), start: start, end: end)
            try await builder.addSamples([sample])
        }
        try await builder.endCollection(at: end)
        guard let workout = try await builder.finishWorkout() else { throw HealthKitError.unavailable }
        if !locations.isEmpty { try await writeRoute(locations, to: workout) }
        return workout
    }

    /// For an outdoor activity the Apple Watch saved (silent recording from the iPhone):
    /// returns it once it has synced to this iPhone's Health store, attaching the iPhone's
    /// own GPS route when the watch couldn't record one. Nil while it hasn't synced yet.
    func adoptWatchWorkout(uuid: String, attachingRoute locations: [CLLocation]) async throws -> HKWorkout? {
        guard let id = UUID(uuidString: uuid), let workout = try await healthKitWorkouts(ids: [id]).first else { return nil }
        if !locations.isEmpty { try await writeRoute(locations, to: workout) }
        return workout
    }

    private func writeRoute(_ locations: [CLLocation], to workout: HKWorkout) async throws {
        let builder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        for start in stride(from: 0, to: locations.count, by: 1_000) {
            let end = min(start + 1_000, locations.count)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                builder.insertRouteData(Array(locations[start..<end])) { success, error in
                    if let error { continuation.resume(throwing: error) }
                    else if success { continuation.resume(returning: ()) }
                    else { continuation.resume(throwing: HealthKitError.unavailable) }
                }
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.finishRoute(
                with: workout,
                metadata: ["com.bryandijkh.quantivita.mergedRoute": true, "com.bryandijkh.quantivita.routePointCount": locations.count]
            ) { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: ()) }
            }
        }
    }
}

private extension HKWorkoutActivityType {
    var quantivitaCode: Int {
        switch self {
        case .running: return 1
        case .walking: return 2
        case .cycling: return 3
        case .swimming: return 4
        case .functionalStrengthTraining, .traditionalStrengthTraining: return 5
        case .highIntensityIntervalTraining: return 6
        case .yoga: return 7
        case .hiking: return 8
        case .elliptical: return 9
        case .rowing: return 10
        case .climbing: return 11
        case .pilates: return 12
        case .dance: return 13
        case .stairClimbing: return 14
        case .tennis: return 15
        case .soccer: return 16
        case .basketball: return 17
        case .coreTraining: return 18
        case .paddleSports: return 19
        default: return 0
        }
    }

    static func quantivitaActivity(for code: Int) -> HKWorkoutActivityType {
        switch code {
        case 1: return .running
        case 2: return .walking
        case 3: return .cycling
        case 4: return .swimming
        case 5: return .functionalStrengthTraining
        case 6: return .highIntensityIntervalTraining
        case 7: return .yoga
        case 8: return .hiking
        case 9: return .elliptical
        case 10: return .rowing
        case 11: return .climbing
        case 12: return .pilates
        case 13: return .dance
        case 14: return .stairClimbing
        case 15: return .tennis
        case 16: return .soccer
        case 17: return .basketball
        case 18: return .coreTraining
        case 19: return .paddleSports
        default: return .mixedCardio
        }
    }

    var displayName: String {
        switch self {
        case .running: return "Running"
        case .walking: return "Walking"
        case .cycling: return "Cycling"
        case .swimming: return "Swimming"
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "Strength training"
        case .highIntensityIntervalTraining: return "HIIT"
        case .yoga: return "Yoga"
        case .hiking: return "Hiking"
        case .elliptical: return "Elliptical"
        case .rowing: return "Rowing"
        case .climbing: return "Rock Climbing"
        case .pilates: return "Pilates"
        case .dance: return "Dance"
        case .stairClimbing: return "Stair Climbing"
        case .tennis: return "Tennis"
        case .soccer: return "Soccer"
        case .basketball: return "Basketball"
        case .coreTraining: return "Core Training"
        case .paddleSports: return "Paddling"
        default: return "Workout"
        }
    }
}
