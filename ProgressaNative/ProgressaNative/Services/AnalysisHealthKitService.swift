import CoreLocation
import HealthKit

protocol AnalysisHealthServing {
    /// True while iOS still has to ask for something Performance reads.
    func needsPermission() async -> Bool
    func requestPermission() async throws
    /// Runs and rides since `since`, with splits and power, newest first.
    func activities(since: Date) async -> [AnalysisWorkout]
}

/// Runs and rides from Apple Health for Performance. Read only; nothing leaves the phone except the
/// id and time of a workout that Strava wrote, to find its power data. The readings are the same
/// ones Quantivita's HealthKitService takes.
actor AnalysisHealthKitService: AnalysisHealthServing {
    private let store = HKHealthStore()
    /// Workouts in Apple Health never change, so each is read once per launch. Except the last day:
    /// a route from Apple Watch can arrive after its workout.
    private var known: [UUID: AnalysisWorkout] = [:]

    private static var readTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [
            HKObjectType.workoutType(), HKSeriesType.workoutRoute(), HKQuantityType(.heartRate),
            HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling),
        ]
        if #available(iOS 17.0, *) { types.insert(HKQuantityType(.cyclingPower)) }
        return types
    }

    func needsPermission() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        return (try? await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)) == .shouldRequest
    }

    func requestPermission() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
        known = [:]
    }

    func activities(since: Date) async -> [AnalysisWorkout] {
        guard HKHealthStore.isHealthDataAvailable() else { return [] }
        let sports = NSCompoundPredicate(orPredicateWithSubpredicates: [HKQuery.predicateForWorkouts(with: .running), HKQuery.predicateForWorkouts(with: .cycling)])
        let period = HKQuery.predicateForSamples(withStart: since, end: nil)
        let found: [HKWorkout] = await samples(.workoutType(), NSCompoundPredicate(andPredicateWithSubpredicates: [period, sports]), ascending: false)
        var result: [AnalysisWorkout] = []
        for workout in found {
            if Task.isCancelled { break }
            if let ready = known[workout.uuid] { result.append(ready); continue }
            let ready = await activity(workout)
            if workout.endDate.timeIntervalSinceNow < -86_400 { known[workout.uuid] = ready }
            result.append(ready)
        }
        return result
    }

    private func activity(_ workout: HKWorkout) async -> AnalysisWorkout {
        let isRide = workout.workoutActivityType == .cycling
        var result = AnalysisWorkout(
            id: workout.uuid.uuidString, title: isRide ? "Cycling" : "Running", startTime: workout.startDate, durationMinutes: workout.duration / 60,
            distanceMeters: workout.totalDistance?.doubleValue(for: .meter()) ?? 0, averageHeartRate: await averageHeartRate(workout),
            typeCode: isRide ? AnalysisWorkout.ride : AnalysisWorkout.run
        )
        result.isFromStrava = workout.sourceRevision.source.bundleIdentifier == "com.strava.stravaride"
        result.elapsedSeconds = workout.endDate.timeIntervalSince(workout.startDate)
        let events = workout.workoutEvents ?? []
        if isRide {
            guard #available(iOS 17.0, *) else { return result }
            let type = HKQuantityType(.cyclingPower)
            result.avgPowerWatts = workout.statistics(for: type)?.averageQuantity()?.doubleValue(for: .watt())
            if !events.contains(where: { $0.type == .pause || $0.type == .motionPaused }) {
                let power: [HKQuantitySample] = await samples(type, HKQuery.predicateForObjects(from: workout), ascending: true)
                result.normalizedPowerWatts = ActivityReadings.normalizedPower(
                    power.map { .init(start: $0.startDate, end: $0.endDate, watts: $0.quantity.doubleValue(for: .watt())) },
                    start: workout.startDate, end: workout.endDate
                )
            }
        } else {
            result.kilometerSplits = ActivityReadings.splits(await route(workout), events: events)
        }
        return result
    }

    private func averageHeartRate(_ workout: HKWorkout) async -> Double {
        await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: HKQuantityType(.heartRate), quantitySamplePredicate: HKQuery.predicateForObjects(from: workout), options: .discreteAverage) { _, statistics, _ in
                continuation.resume(returning: statistics?.averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())) ?? 0)
            }
            store.execute(query)
        }
    }

    private func samples<Sample: HKSample>(_ type: HKSampleType, _ predicate: NSPredicate, ascending: Bool) async -> [Sample] {
        await withCheckedContinuation { continuation in
            let order = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: ascending)]
            store.execute(HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: order) { _, samples, _ in
                continuation.resume(returning: samples as? [Sample] ?? [])
            })
        }
    }

    private func route(_ workout: HKWorkout) async -> [CLLocation] {
        let routes: [HKWorkoutRoute] = await samples(HKSeriesType.workoutRoute(), HKQuery.predicateForObjects(from: workout), ascending: true)
        var locations: [CLLocation] = []
        for route in routes {
            // A route that cannot be read completely gives no splits instead of wrong ones.
            guard let part = await self.locations(route) else { return [] }
            locations += part
        }
        return ActivityReadings.withoutDuplicates(locations)
    }

    private func locations(_ route: HKWorkoutRoute) async -> [CLLocation]? {
        await withCheckedContinuation { continuation in
            var locations: [CLLocation] = []
            store.execute(HKWorkoutRouteQuery(route: route) { _, chunk, done, error in
                if let chunk { locations += chunk }
                if error != nil { continuation.resume(returning: nil) } else if done { continuation.resume(returning: locations) }
            })
        }
    }
}

/// Splits and normalized power from raw readings, with the rules Quantivita uses.
enum ActivityReadings {
    struct PowerSample {
        let start, end: Date
        let watts: Double
    }

    /// GPS-derived complete kilometres only. Sparse routes are omitted, never bridged.
    /// Boundary times are interpolated between actual neighbouring GPS observations.
    static func splits(_ route: [CLLocation], events: [HKWorkoutEvent]) -> [KilometerSplit] {
        let points = route.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 30 }
        guard points.count > 1 else { return [] }
        let pauses = events.filter { [.pause, .resume, .motionPaused, .motionResumed].contains($0.type) }
            .sorted { $0.dateInterval.start < $1.dateInterval.start }
        var paused = false
        var eventIndex = 0
        var distance = 0.0
        var seconds = 0.0
        var splits: [KilometerSplit] = []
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
                splits.append(KilometerSplit(distanceMeters: 1000, durationSeconds: seconds + elapsed))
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

    /// Needs complete, contiguous one-second power records; sparse exports stay unknown. Times count
    /// in whole seconds, as Quantivita stores them.
    static func normalizedPower(_ samples: [PowerSample], start: Date, end: Date) -> Double? {
        func whole(_ date: Date) -> Date { Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) }
        let rows = samples.map { PowerSample(start: whole($0.start), end: whole($0.end), watts: $0.watts) }.sorted { $0.start < $1.start }
        guard rows.count >= 30, abs(end.timeIntervalSince(start) - Double(rows.count)) < 1 else { return nil }
        var expected = start
        for row in rows {
            guard row.watts.isFinite, row.watts >= 0, abs(row.start.timeIntervalSince(expected)) < 0.1,
                  abs(row.end.timeIntervalSince(row.start) - 1) < 0.1 else { return nil }
            expected = row.end
        }
        guard abs(expected.timeIntervalSince(end)) < 0.1 else { return nil }
        let values = rows.map(\.watts)
        var rolling = values.prefix(30).reduce(0, +)
        var fourthPowers = pow(rolling / 30, 4)
        for index in 30..<max(values.count, 30) {
            rolling += values[index] - values[index - 30]
            fourthPowers += pow(rolling / 30, 4)
        }
        return pow(fourthPowers / Double(values.count - 29), 0.25)
    }

    static func withoutDuplicates(_ locations: [CLLocation]) -> [CLLocation] {
        struct Key: Hashable { let milliseconds: Int64; let latitude, longitude: Double }
        var seen = Set<Key>()
        return locations.sorted { $0.timestamp < $1.timestamp }.filter {
            seen.insert(Key(milliseconds: Int64(($0.timestamp.timeIntervalSince1970 * 1000).rounded()), latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)).inserted
        }
    }
}
