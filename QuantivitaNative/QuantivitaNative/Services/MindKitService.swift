import Foundation
import HealthKit

/// HealthKit access for Mindfulness: mindfulSession read/write, heart rate + HRV read, and
/// State of Mind read/write on iOS 18+ (docs/design/mind/PROMPT.md §7). Deliberately its own
/// service rather than folded into HealthKitService — that one's `requestAuthorization()`
/// runs broadly at onboarding, while Mind's own grant is asked for lazily, on first session
/// start, with its own explanation string (§7 "Vraag pas bij de eerste sessie").
final class MindKitService {
    static let shared = MindKitService()

    private let store = HKHealthStore()
    private var didRequestAuthorization = false

    private var mindfulSessionType: HKCategoryType { HKObjectType.categoryType(forIdentifier: .mindfulSession)! }
    private var heartRateType: HKQuantityType { HKObjectType.quantityType(forIdentifier: .heartRate)! }
    private var hrvType: HKQuantityType { HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN)! }

    // MARK: - Authorization

    /// Scoped to exactly what Mindfulness needs — heart rate/HRV read is already granted by
    /// HealthKitService's broad onboarding request in practice, but this asks for it again
    /// explicitly so the feature works correctly even standing alone (e.g. in a unit/UI test
    /// harness, or if onboarding's own grant was ever declined).
    func requestAuthorizationIfNeeded() async throws {
        guard !didRequestAuthorization else { return }
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.unavailable }
        var reads: Set<HKObjectType> = [mindfulSessionType, heartRateType, hrvType]
        var shares: Set<HKSampleType> = [mindfulSessionType]
        if #available(iOS 18.0, *) {
            reads.insert(HKObjectType.stateOfMindType())
            shares.insert(HKObjectType.stateOfMindType())
        }
        try await store.requestAuthorization(toShare: shares, read: reads)
        didRequestAuthorization = true
    }

    // MARK: - Save

    /// Writes the Quantivita mindfulSession category sample directly from the iPhone — the
    /// no-watch path (§4 "Zonder Watch"). When recording with the Watch, WatchMindManager
    /// writes the equivalent sample itself instead (same metadata shape), since it's the
    /// device that actually measured the heart rate.
    @discardableResult
    func saveMindfulSession(
        type: MindSessionType, start: Date, end: Date, externalId: String,
        heartRateAvgBpm: Double? = nil, heartRateStartBpm: Double? = nil, heartRateEndBpm: Double? = nil
    ) async throws -> UUID {
        let metadata = MindHealthMetadata.build(
            typeRawValue: type.rawValue, externalId: externalId,
            heartRateAvgBpm: heartRateAvgBpm, heartRateStartBpm: heartRateStartBpm, heartRateEndBpm: heartRateEndBpm
        )
        let sample = HKCategorySample(
            type: mindfulSessionType, value: HKCategoryValue.notApplicable.rawValue,
            start: start, end: end, metadata: metadata
        )
        try await store.save(sample)
        return sample.uuid
    }

    /// The exact subset of HKStateOfMind.Label with an honest match to Quantivita's own
    /// check-in tags (§5: Calm, Relieved, Focused, Grateful, Tired, Stressed). Apple's enum
    /// has no "Focused", and "Tired" only approximately matches `.drained` — rather than
    /// invent a label Apple doesn't model, unmapped tags are simply left out of the
    /// HKStateOfMind sample's `labels` (valence still carries the real signal); Quantivita's
    /// own local MindCheckIn.labels keeps the exact tag the user picked regardless.
    @available(iOS 18.0, *)
    static func healthKitLabel(forTag tag: String) -> HKStateOfMind.Label? {
        switch tag {
        case "Calm": return .calm
        case "Relieved": return .relieved
        case "Grateful": return .grateful
        case "Stressed": return .stressed
        case "Tired": return .drained
        default: return nil // "Focused" has no HKStateOfMind.Label equivalent.
        }
    }

    /// Writes an HKStateOfMind(.momentaryEmotion) sample (§5 "Save check-in"). Returns
    /// whether it was actually written to Health — false on anything pre-iOS 18, so the
    /// caller falls back to MindSettingsStore's local-only check-in storage.
    @discardableResult
    func saveCheckIn(_ checkIn: MindCheckIn, at date: Date) async -> Bool {
        guard #available(iOS 18.0, *) else { return false }
        let labels = checkIn.labels.compactMap(Self.healthKitLabel(forTag:))
        let sample = HKStateOfMind(
            date: date, kind: .momentaryEmotion, valence: checkIn.valence,
            labels: labels, associations: []
        )
        do {
            try await store.save(sample)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Read

    /// Every mindfulSession + State of Mind entry from the last `daysBack` days, deduplicated
    /// against Quantivita's own local session history (§2 "All mindful moments").
    func fetchMoments(daysBack: Int = 30) async throws -> [MindMoment] {
        guard HKHealthStore.isHealthDataAvailable() else { return [] }
        // Home can be the first Mind screen the user ever opens, before any session has
        // asked for access — HealthKit throws .errorAuthorizationNotDetermined on these reads
        // otherwise, since it requires at least one requestAuthorization call up front.
        try await requestAuthorizationIfNeeded()
        let start = Calendar.current.date(byAdding: .day, value: -daysBack, to: Date()) ?? Date.distantPast
        async let samples = fetchMindfulSamples(from: start, to: Date())
        async let stateOfMind = fetchStateOfMind(from: start, to: Date())
        let local = MindSettingsStore.shared.recentSessions()
        return MindMomentDeduplicator.moments(samples: try await samples, stateOfMind: try await stateOfMind, localSessions: local)
    }

    /// Today's total mindful minutes across every source — the small Mind card on Health ›
    /// Today (§1).
    func todayMindfulMinutes() async throws -> Double {
        try await requestAuthorizationIfNeeded()
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let samples = try await fetchMindfulSamples(from: startOfDay, to: Date())
        return samples.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) / 60 }
    }

    private func fetchMindfulSamples(from start: Date, to end: Date) async throws -> [RawMindfulSample] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: mindfulSessionType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                let mapped = (samples as? [HKCategorySample] ?? []).map { sample -> RawMindfulSample in
                    RawMindfulSample(
                        uuid: sample.uuid,
                        start: sample.startDate,
                        end: sample.endDate,
                        sourceBundleId: sample.sourceRevision.source.bundleIdentifier,
                        sourceName: sample.sourceRevision.source.name,
                        externalId: sample.metadata?[HKMetadataKeyExternalUUID] as? String
                    )
                }
                continuation.resume(returning: mapped)
            }
            store.execute(query)
        }
    }

    private func fetchStateOfMind(from start: Date, to end: Date) async throws -> [RawStateOfMindSample] {
        guard #available(iOS 18.0, *) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: HKObjectType.stateOfMindType(), predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                let mapped = (samples as? [HKStateOfMind] ?? []).map { sample in
                    RawStateOfMindSample(
                        uuid: sample.uuid, date: sample.startDate, valence: sample.valence,
                        labels: sample.labels.compactMap(Self.displayLabel(for:))
                    )
                }
                continuation.resume(returning: mapped)
            }
            store.execute(query)
        }
    }

    @available(iOS 18.0, *)
    private static func displayLabel(for label: HKStateOfMind.Label) -> String? {
        switch label {
        case .calm: return "Calm"
        case .relieved: return "Relieved"
        case .grateful: return "Grateful"
        case .stressed: return "Stressed"
        case .drained: return "Tired"
        default: return nil
        }
    }

    /// Heart rate samples strictly inside [start, end], for the summary screen's before/after
    /// and small chart (§5).
    func fetchHeartRateSeries(from start: Date, to end: Date) async throws -> [Double] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: heartRateType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                let unit = HKUnit.count().unitDivided(by: .minute())
                let values = (samples as? [HKQuantitySample] ?? []).map { $0.quantity.doubleValue(for: unit) }
                continuation.resume(returning: values)
            }
            store.execute(query)
        }
    }

    /// Real HRV samples found strictly before `sessionStart` and strictly after `sessionEnd`,
    /// within `window` — nil on either side means "don't show the HRV row at all" (§5:
    /// "alleen tonen als Health een HRV-meting heeft van vlak voor en na de sessie").
    func fetchHRVBeforeAfter(sessionStart: Date, sessionEnd: Date, window: TimeInterval = 30 * 60) async throws -> (before: Double?, after: Double?) {
        async let before = latestHRV(from: sessionStart.addingTimeInterval(-window), to: sessionStart)
        async let after = latestHRV(from: sessionEnd, to: sessionEnd.addingTimeInterval(window))
        return (try await before, try await after)
    }

    private func latestHRV(from start: Date, to end: Date) async throws -> Double? {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: hrvType, predicate: predicate, limit: 1, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                let value = (samples as? [HKQuantitySample])?.first?.quantity.doubleValue(for: .secondUnit(with: .milli))
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    /// Fires `onChange` whenever a new mindfulSession (from any source, including Apple's own
    /// Mindfulness app) appears — §2 "HealthKit-observer zodat nieuwe Apple-momenten vanzelf
    /// verschijnen". Foreground-only (no background delivery entitlement requested): good
    /// enough for "while MindHome is open", which is the only case the spec asks for.
    @discardableResult
    func observeMindfulSessionChanges(onChange: @escaping () -> Void) -> HKObserverQuery {
        let query = HKObserverQuery(sampleType: mindfulSessionType, predicate: nil) { _, completionHandler, _ in
            onChange()
            completionHandler()
        }
        store.execute(query)
        return query
    }

    func stopObserving(_ query: HKObserverQuery) {
        store.stop(query)
    }
}
