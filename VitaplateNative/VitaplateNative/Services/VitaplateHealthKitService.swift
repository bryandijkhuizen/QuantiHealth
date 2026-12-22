import Foundation
import HealthKit
import Observation

/// Everything that touches HealthKit. Reads weight, height, birth date, sex and energy burned,
/// and keeps what is logged here the same in Apple Health. Nothing is asked until `connect()`.
@MainActor
@Observable
final class VitaplateHealthKitService {
    enum State: Equatable {
        /// No Health on this device, or switched off for tests and example data.
        case unavailable
        case notConnected
        case connected
    }

    private(set) var state: State
    private(set) var snapshot = HealthSnapshot()
    /// False when Health does not let Vitaplate save food.
    private(set) var savesFood = true

    @ObservationIgnored private let store: HKHealthStore?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var known: [HealthEntry]?
    @ObservationIgnored private var syncTask: Task<Void, Never>?

    private static let connectedKey = "VPHealthConnected"
    private static let fullSyncKey = "VPHealthFullSync"
    private static let entryKey = "VPEntry"
    private static let markKey = "VPMark"

    private static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.bodyMass), HKQuantityType(.height),
        HKQuantityType(.activeEnergyBurned), HKQuantityType(.basalEnergyBurned),
        HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex),
    ]

    private static let foodTypes: [HKQuantityTypeIdentifier] = [
        .dietaryEnergyConsumed, .dietaryProtein, .dietaryCarbohydrates, .dietaryFatTotal,
        .dietaryFatSaturated, .dietaryFiber, .dietarySodium,
    ]

    init(isEnabled: Bool = true, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if isEnabled, HKHealthStore.isHealthDataAvailable() {
            store = HKHealthStore()
            state = defaults.bool(forKey: Self.connectedKey) ? .connected : .notConnected
        } else {
            store = nil
            state = .unavailable
        }
    }

    #if DEBUG
    /// Stand-in for previews and screenshots: shows as connected, never talks to HealthKit.
    init(sample: HealthSnapshot) {
        defaults = .standard
        store = nil
        state = .connected
        snapshot = sample
    }
    #endif

    /// Asks for access. Called only from a Connect button.
    func connect() async {
        guard let store else { return }
        do {
            try await store.requestAuthorization(
                toShare: Set(Self.foodTypes.map { HKQuantityType($0) }), read: Self.readTypes
            )
        } catch {
            return
        }
        defaults.set(true, forKey: Self.connectedKey)
        // Everything logged before now goes to Health once.
        defaults.set(true, forKey: Self.fullSyncKey)
        known = nil
        state = .connected
        await refresh()
    }

    /// Reads what Health has. Empty parts stay empty: denied and missing look the same.
    func refresh(now: Date = .now) async {
        guard let store, state == .connected else { return }
        var result = HealthSnapshot()
        if let sample = await latest(.bodyMass, in: store) {
            result.weightKg = sample.quantity.doubleValue(for: .gramUnit(with: .kilo))
            result.weightDate = sample.endDate
        }
        if let sample = await latest(.height, in: store) {
            result.heightCm = sample.quantity.doubleValue(for: .meterUnit(with: .centi))
        }
        result.birthYear = (try? store.dateOfBirthComponents())?.year
        switch (try? store.biologicalSex())?.biologicalSex {
        case .female: result.sex = .female
        case .male: result.sex = .male
        default: result.sex = nil
        }
        result.energyDays = await energyDays(until: now, in: store)
        savesFood = store.authorizationStatus(for: HKQuantityType(.dietaryEnergyConsumed)) == .sharingAuthorized
        if result != snapshot { snapshot = result }
    }

    private func latest(_ identifier: HKQuantityTypeIdentifier, in store: HKHealthStore) async -> HKQuantitySample? {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1
        )
        return try? await query.result(for: store).first
    }

    /// Active and resting energy per day for the 28 days before today.
    private func energyDays(until now: Date, in store: HKHealthStore) async -> [EnergyDay] {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -ExpenditureRule.windowDays, to: end) else { return [] }

        func sums(_ identifier: HKQuantityTypeIdentifier) async -> [Date: Double] {
            let query = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(
                    type: HKQuantityType(identifier), predicate: HKQuery.predicateForSamples(withStart: start, end: end)
                ),
                options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1)
            )
            guard let collection = try? await query.result(for: store) else { return [:] }
            var result: [Date: Double] = [:]
            collection.enumerateStatistics(from: start, to: end) { statistics, _ in
                if let sum = statistics.sumQuantity() {
                    result[calendar.startOfDay(for: statistics.startDate)] = sum.doubleValue(for: .kilocalorie())
                }
            }
            return result
        }

        let active = await sums(.activeEnergyBurned)
        let resting = await sums(.basalEnergyBurned)
        return Set(active.keys).union(resting.keys).sorted().map {
            EnergyDay(date: $0, active: active[$0], resting: resting[$0])
        }
    }

    // MARK: Food

    /// Makes Health match these entries, on the days where something changed since the last call.
    func sync(_ entries: [HealthEntry], now: Date = .now) {
        guard store != nil, state == .connected else { return }
        let previous = syncTask
        syncTask = Task {
            await previous?.value
            await run(entries, now: now)
        }
    }

    private func run(_ entries: [HealthEntry], now: Date) async {
        guard let store else { return }
        savesFood = store.authorizationStatus(for: HKQuantityType(.dietaryEnergyConsumed)) == .sharingAuthorized
        guard savesFood else { return }
        let calendar = Calendar.current
        var days: Set<Date>
        if let known {
            days = HealthSyncRule.changedDays(before: known, after: entries)
        } else if defaults.bool(forKey: Self.fullSyncKey) {
            days = Set(entries.map(\.day))
            defaults.set(false, forKey: Self.fullSyncKey)
        } else {
            // After a launch: check the last two weeks, in case a save did not get through.
            let today = calendar.startOfDay(for: now)
            days = Set((0..<14).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) })
        }
        known = entries
        let byDay = Dictionary(grouping: entries, by: \.day)
        for day in days.sorted() {
            await reconcile(day, byDay[day] ?? [], in: store, calendar: calendar)
        }
    }

    private func reconcile(_ day: Date, _ entries: [HealthEntry], in store: HKHealthStore, calendar: Calendar) async {
        guard let end = calendar.date(byAdding: .day, value: 1, to: day),
              let saved = await savedEntries(from: day, to: end, in: store)
        else { return }
        let plan = HealthSyncRule.plan(entries: entries, saved: saved)
        for id in plan.remove { await remove(id, in: store) }
        for entry in entries where plan.write.contains(entry.id) { await write(entry, in: store, calendar: calendar) }
    }

    /// What Vitaplate saved in Health in this period. Every entry has an energy sample, so that is what is read.
    private func savedEntries(from start: Date, to end: Date, in store: HKHealthStore) async -> [HealthSyncRule.Saved]? {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end),
            HKQuery.predicateForObjects(from: HKSource.default()),
        ])
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.dietaryEnergyConsumed), predicate: predicate)],
            sortDescriptors: []
        )
        guard let samples = try? await query.result(for: store) else { return nil }
        return samples.compactMap { sample in
            guard let raw = sample.metadata?[Self.entryKey] as? String, let id = UUID(uuidString: raw) else { return nil }
            return HealthSyncRule.Saved(id: id, mark: sample.metadata?[Self.markKey] as? String ?? "")
        }
    }

    private func remove(_ id: UUID, in store: HKHealthStore) async {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(withMetadataKey: Self.entryKey, allowedValues: [id.uuidString]),
            HKQuery.predicateForObjects(from: HKSource.default()),
        ])
        _ = try? await store.deleteObjects(of: HKCorrelationType(.food), predicate: predicate)
        for identifier in Self.foodTypes {
            _ = try? await store.deleteObjects(of: HKQuantityType(identifier), predicate: predicate)
        }
    }

    private func write(_ entry: HealthEntry, in store: HKHealthStore, calendar: Calendar) async {
        let date = entry.date(calendar: calendar)
        let metadata: [String: Any] = [
            Self.entryKey: entry.id.uuidString, Self.markKey: entry.mark, HKMetadataKeyFoodType: entry.name,
        ]
        var samples: Set<HKSample> = []
        func add(_ identifier: HKQuantityTypeIdentifier, _ value: Double?, _ unit: HKUnit) {
            let type = HKQuantityType(identifier)
            // Energy is always saved: it is how an entry is found again. A nutrient of zero adds nothing.
            guard let value, value > 0 || identifier == .dietaryEnergyConsumed, value >= 0,
                  store.authorizationStatus(for: type) == .sharingAuthorized
            else { return }
            samples.insert(HKQuantitySample(
                type: type, quantity: HKQuantity(unit: unit, doubleValue: value), start: date, end: date, metadata: metadata
            ))
        }
        let nutrients = entry.nutrients
        add(.dietaryEnergyConsumed, nutrients.kcal, .kilocalorie())
        add(.dietaryProtein, nutrients.protein, .gram())
        add(.dietaryCarbohydrates, nutrients.carbs, .gram())
        add(.dietaryFatTotal, nutrients.fat, .gram())
        add(.dietaryFatSaturated, nutrients.saturatedFat, .gram())
        add(.dietaryFiber, nutrients.fibre, .gram())
        add(.dietarySodium, nutrients.salt.map(HealthSyncRule.sodiumGrams), .gram())
        guard !samples.isEmpty else { return }
        // Saving the meal also saves its parts. A failure is found again at the next launch.
        try? await store.save(HKCorrelation(
            type: HKCorrelationType(.food), start: date, end: date, objects: samples, metadata: metadata
        ))
    }
}
