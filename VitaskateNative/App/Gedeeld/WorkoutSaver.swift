import CoreLocation
import HealthKit
import VitaskateKit

/// Schrijft een WorkoutPlan naar Apple Gezondheid.
@MainActor
enum WorkoutSaver {
    static let store = HKHealthStore()
    static let distance = HKQuantityType(.distanceSkatingSports)
    static let heartRate = HKQuantityType(.heartRate)
    static let energy = HKQuantityType(.activeEnergyBurned)

    enum SaveError: LocalizedError {
        case unavailable, notAllowed
        var errorDescription: String? {
            switch self {
            case .unavailable: "Apple Gezondheid is op dit toestel niet beschikbaar."
            case .notAllowed: "Vitaskate mag geen trainingen bewaren. Zet dat aan in Gezondheid, bij Apps."
            }
        }
    }

    /// Alleen wat we echt lezen of schrijven (KO-26). Hartslag en energie schrijven we niet zelf;
    /// schrijfrecht is wel nodig om bestaande metingen bij opnieuw opslaan weer te koppelen.
    static func requestAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw SaveError.unavailable }
        let types: Set<HKSampleType> = [.workoutType(), HKSeriesType.workoutRoute(), distance, heartRate, energy]
        try await store.requestAuthorization(toShare: types, read: types)
    }

    static func configuration(venue: Venue) -> HKWorkoutConfiguration {
        let c = HKWorkoutConfiguration()
        c.activityType = .skatingSports
        c.locationType = venue == .indoor ? .indoor : .outdoor
        return c
    }

    private static func mayShare(_ t: HKObjectType) -> Bool { store.authorizationStatus(for: t) == .sharingAuthorized }

    /// Rondt een lopende training af.
    static func finish(_ b: HKWorkoutBuilder, plan: WorkoutPlan) async throws {
        guard mayShare(.workoutType()) else { throw SaveError.notAllowed }
        if mayShare(distance), !plan.pieces.isEmpty {
            try await b.addSamples(plan.pieces.map { p in
                HKQuantitySample(type: distance, quantity: HKQuantity(unit: .meter(), doubleValue: p.meters),
                                 start: p.start, end: p.end, metadata: sync(p.syncID, plan.version))
            })
        }
        if !plan.pieces.isEmpty {
            try await b.addWorkoutEvents(plan.pieces.map { p in
                var m: [String: Any] = ["VitaskateLapIsEstimate": p.isEstimate]
                if let s = p.source { m["VitaskateLapSource"] = s.rawValue }
                return HKWorkoutEvent(type: p.kind == .lap ? .lap : .segment,
                                      dateInterval: DateInterval(start: p.start, end: p.end), metadata: m)
            })
        }
        var m: [String: Any] = sync(plan.syncID, plan.version)
        m[HKMetadataKeyIndoorWorkout] = plan.indoor
        m[HKMetadataKeyWorkoutBrandName] = "Vitaskate"
        m["VitaskateSport"] = plan.sport.rawValue
        m["VitaskateSessionKind"] = plan.sessionKind
        if let l = plan.lapLength { m[HKMetadataKeyLapLength] = HKQuantity(unit: .meter(), doubleValue: l) }
        // KO-29: HealthKit kent geen snelheidsmeting voor schaatsen. Gemiddelde en hoogste snelheid
        // gaan daarom mee als gegevens van de training; de snelheid per punt zit in de route.
        let mps = HKUnit.meter().unitDivided(by: .second())
        if let v = plan.averageSpeed { m[HKMetadataKeyAverageSpeed] = HKQuantity(unit: mps, doubleValue: v) }
        if let v = plan.maximumSpeed { m[HKMetadataKeyMaximumSpeed] = HKQuantity(unit: mps, doubleValue: v) }
        try await b.addMetadata(m)

        if plan.route.count > 1, mayShare(HKSeriesType.workoutRoute()),
           let r = b.seriesBuilder(for: .workoutRoute()) as? HKWorkoutRouteBuilder {
            let points = plan.route.map { p in
                CLLocation(coordinate: .init(latitude: p.latitude, longitude: p.longitude), altitude: p.altitude,
                           horizontalAccuracy: p.accuracy, verticalAccuracy: 10, course: p.course, speed: p.speed,
                           timestamp: plan.start.addingTimeInterval(p.t))
            }
            for i in stride(from: 0, to: points.count, by: 500) {
                try await r.insertRouteData(Array(points[i..<min(i + 500, points.count)]))
            }
            try await r.addMetadata(sync(plan.routeSyncID, plan.version))
            // Niet zelf finishRoute aanroepen: de route sluit af met de training.
        }
        try await b.endCollection(at: plan.end)
        // Geen training en ook geen fout betekent: opgeslagen, maar het toestel is vergrendeld (KO-28).
        _ = try await b.finishWorkout()
    }

    private static func sync(_ id: String, _ version: Int) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: id, HKMetadataKeySyncVersion: version]
    }

    /// Slaat een sessie opnieuw op vanuit het bestand (FO-11). Staat hij er al, dan gebeurt er niets.
    static func saveAgain(_ plan: WorkoutPlan) async throws {
        guard mayShare(.workoutType()) else { throw SaveError.notAllowed }
        if try await isSaved(plan) { return }

        let span = HKQuery.predicateForSamples(withStart: plan.start, end: plan.end, options: .strictStartDate)
        var measured: [HKSample] = []
        for type in [heartRate, energy] where mayShare(type) { measured += try await samples(type, span) }
        do {
            try await rebuild(plan, with: measured)
        } catch where !measured.isEmpty {
            // Metingen van een ander apparaat zijn misschien niet te koppelen. Dan liever een
            // training zonder hartslag dan geen training. Zelfde sync-id, dus nooit twee.
            try await rebuild(plan, with: [])
        }
    }

    private static func rebuild(_ plan: WorkoutPlan, with measured: [HKSample]) async throws {
        let b = HKWorkoutBuilder(healthStore: store, configuration: configuration(venue: plan.indoor ? .indoor : .outdoor),
                                 device: .local())
        do {
            try await b.beginCollection(at: plan.start)
            let pauses = plan.pauses.flatMap { p in
                [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: p.lowerBound, duration: 0), metadata: nil),
                 HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: p.upperBound, duration: 0), metadata: nil)]
            }
            if !pauses.isEmpty { try await b.addWorkoutEvents(pauses) }
            if !measured.isEmpty { try await b.addSamples(measured) }
            try await finish(b, plan: plan)
        } catch {
            b.discardWorkout()
            throw error
        }
    }

    static func isSaved(_ plan: WorkoutPlan) async throws -> Bool {
        let p = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, operatorType: .equalTo, value: plan.syncID)
        return try await !samples(.workoutType(), p).isEmpty
    }

    private static func samples(_ type: HKSampleType, _ p: NSPredicate) async throws -> [HKSample] {
        try await HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: p)], sortDescriptors: []).result(for: store)
    }
}
