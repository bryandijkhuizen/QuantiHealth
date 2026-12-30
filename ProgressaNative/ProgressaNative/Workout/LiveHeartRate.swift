import Foundation
import HealthKit

/// Where live heart rate comes from. Today Apple Health; an Apple Watch app can take its place.
@MainActor
protocol HeartRateSource: AnyObject {
    func start(since: Date, onReading: @escaping @MainActor (_ bpm: Double, _ date: Date) -> Void)
    func stop()
}

struct HeartRateReading: Equatable {
    /// Older than this is not "now" any more and is no longer shown.
    static let lifetime: TimeInterval = 120
    let bpm: Int
    let date: Date
    var expiresAt: Date { date.addingTimeInterval(Self.lifetime) }
    func current(at now: Date) -> Int? { now < expiresAt ? bpm : nil }
}

@MainActor
final class LiveHeartRate: ObservableObject {
    @Published private(set) var reading: HeartRateReading?
    private let source: any HeartRateSource
    private var isRunning = false

    init(source: any HeartRateSource) { self.source = source }

    func setRunning(_ running: Bool) {
        guard running != isRunning else { return }
        isRunning = running
        reading = nil
        guard running else { source.stop(); return }
        source.start(since: Date().addingTimeInterval(-HeartRateReading.lifetime)) { [weak self] bpm, date in
            guard let self, self.isRunning, bpm > 0, date > self.reading?.date ?? .distantPast else { return }
            self.reading = HeartRateReading(bpm: Int(bpm.rounded()), date: date)
        }
    }
}

/// Follows heart rate as it arrives in Apple Health on this iPhone: from an Apple Watch that is
/// recording, or a connected sensor whose app writes to Apple Health.
@MainActor
final class HealthHeartRateSource: HeartRateSource {
    private let store = HKHealthStore()
    private var query: HKQuery?

    func start(since: Date, onReading: @escaping @MainActor (Double, Date) -> Void) {
        guard query == nil, HKHealthStore.isHealthDataAvailable(), let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return }
        let handle: @Sendable (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = { _, samples, _, _, _ in
            guard let latest = (samples as? [HKQuantitySample])?.max(by: { $0.endDate < $1.endDate }) else { return }
            let bpm = latest.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), date = latest.endDate
            Task { @MainActor in onReading(bpm, date) }
        }
        let query = HKAnchoredObjectQuery(
            type: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil), anchor: nil,
            limit: HKObjectQueryNoLimit, resultsHandler: handle
        )
        query.updateHandler = handle
        store.execute(query)
        self.query = query
    }

    func stop() {
        if let query { store.stop(query) }
        query = nil
    }
}
