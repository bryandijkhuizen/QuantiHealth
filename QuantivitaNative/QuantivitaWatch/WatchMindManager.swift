import Foundation
import HealthKit

/// The Watch-side half of Mindfulness recording (docs/design/mind/PROMPT.md §4 "Opname op
/// de Watch"). This type uses an HKWorkoutSession(.mindAndBody) purely as a heart-rate sensor, and the real
/// HKWorkout it implicitly builds is **always** discarded (`builder.discardWorkout()`) —
/// what actually gets saved to Health is a plain HKCategorySample(mindfulSession), built by
/// hand from the heart rate this type measured along the way. No "Mind & Body" workout must
/// ever reach Apple Fitness; that's the one hard requirement a real-device test must confirm
/// (see the PR's test report).
@MainActor
final class WatchMindManager: NSObject, ObservableObject {
    @Published var heartRateBpm: Double?
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var runningState: HKWorkoutSessionState = .notStarted
    @Published var lastError: String?
    /// Set once a session is actually saved as a mindfulSession sample — WatchMindView shows
    /// a brief summary.
    @Published var justFinished = false
    @Published var activeType: MindSessionType = .meditate

    /// The running session was picked up after a restart.
    @Published private(set) var wasRecovered = false

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var externalId: String?
    private var startDate: Date?
    private var timer: Timer?
    private var heartRateStartBpm: Double?
    private var heartRateSum: Double = 0
    private var heartRateSampleCount: Int = 0

    var isActive: Bool { runningState == .running || runningState == .paused }

    override init() {
        super.init()
        WorkoutLinkMessenger.shared.addEventHandler { [weak self] event in
            guard let command = WatchMindEndCommand.decode(from: event) else { return }
            Task { @MainActor in self?.handle(command) }
        }
    }

    func start(type: MindSessionType, externalId: String) {
        activeType = type
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .mindAndBody
        configuration.locationType = .indoor
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            self.externalId = externalId
            self.heartRateStartBpm = nil
            self.heartRateSum = 0
            self.heartRateSampleCount = 0
            self.heartRateBpm = nil
            let now = Date()
            self.startDate = now
            session.startActivity(with: now)
            Task {
                try? await builder.beginCollection(at: now)
                try? await session.startMirroringToCompanionDevice()
            }
            startTimer()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Picks up a session that kept running while the app was closed. Its type and id were only
    /// in memory: they come from the iPhone's last message, or are filled in.
    func resume(_ recovered: HKWorkoutSession) {
        guard session == nil else { return }
        let context = WorkoutLinkMessenger.shared.lastKnownContext
        activeType = (context["mindType"] as? String).flatMap(MindSessionType.init) ?? .meditate
        externalId = UUID().uuidString
        startDate = recovered.startDate ?? .now
        let builder = recovered.associatedWorkoutBuilder()
        recovered.delegate = self
        builder.delegate = self
        session = recovered
        self.builder = builder
        runningState = recovered.state
        wasRecovered = true
        startTimer()
    }

    func pause() { session?.pause() }
    func resume() { session?.resume() }

    /// A local "End" tap on the Watch itself (no iPhone involved): always a save.
    func finish() async { await finishAndSave() }

    /// The mirrored-session end command relayed from PhoneMindMirroringService: Mind's
    /// own End needs to distinguish save vs discard (see WatchMindEndCommand).
    private func handle(_ command: WatchMindEndCommand) {
        guard command.externalId == externalId else { return }
        switch command.action {
        case .discard: discard()
        case .save: Task { await finishAndSave() }
        }
    }

    private func finishAndSave() async {
        guard let session, let builder, let startDate, let externalId else { return }
        // Cleared before .end(), whose callback can run while this function waits.
        self.session = nil
        self.builder = nil
        let end = Date()
        if session.state == .paused {
            session.resume()
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        session.stopActivity(with: end)
        session.end()

        let avgBpm = heartRateSampleCount > 0 ? heartRateSum / Double(heartRateSampleCount) : nil
        let endBpm = heartRateBpm
        builder.discardWorkout() // §4: never a saved HKWorkout, no matter what.

        do {
            let metadata = MindHealthMetadata.build(
                typeRawValue: activeType.rawValue, externalId: externalId,
                heartRateAvgBpm: avgBpm, heartRateStartBpm: heartRateStartBpm, heartRateEndBpm: endBpm
            )
            guard let categoryType = HKObjectType.categoryType(forIdentifier: .mindfulSession) else { return }
            let sample = HKCategorySample(type: categoryType, value: HKCategoryValue.notApplicable.rawValue, start: startDate, end: end, metadata: metadata)
            try await store.save(sample)
            WorkoutLinkMessenger.shared.sendEvent(WatchMindSessionSavedEvent(
                externalId: externalId, heartRateStartBpm: heartRateStartBpm, heartRateEndBpm: endBpm,
                heartRateAvgBpm: avgBpm, guidedBreathCount: nil
            ).asEventPayload)
            justFinished = true
        } catch {
            lastError = error.localizedDescription
        }
        stopTimer()
    }

    private func discard() {
        let endingSession = session
        let endingBuilder = builder
        session = nil
        builder = nil
        let end = Date()
        endingSession?.stopActivity(with: end)
        endingSession?.end()
        endingBuilder?.discardWorkout()
        stopTimer()
    }

    func dismissSummary() {
        justFinished = false
        heartRateBpm = nil
        elapsedSeconds = 0
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.startDate else { return }
                self.elapsedSeconds = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

extension WatchMindManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        Task { @MainActor in
            self.runningState = toState
            // The iPhone's own End only calls .end() on its
            // mirrored session, which ends this real session remotely without ever calling
            // finishAndSave() itself — but for Mind, the iPhone always sends a
            // WatchMindEndCommand *before* that happens (see PhoneMindMirroringService.finish/
            // discard), so by the time .ended arrives here session/builder are already nil
            // and this is a no-op. The explicit command, not this delegate callback, is what
            // decides save vs discard for Mind.
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.lastError = error.localizedDescription }
    }
}

extension WatchMindManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        Task { @MainActor in
            for type in collectedTypes {
                guard let quantityType = type as? HKQuantityType,
                      quantityType.identifier == HKQuantityTypeIdentifier.heartRate.rawValue,
                      let statistics = workoutBuilder.statistics(for: quantityType) else { continue }
                let unit = HKUnit.count().unitDivided(by: .minute())
                guard let value = statistics.mostRecentQuantity()?.doubleValue(for: unit) else { continue }
                self.heartRateBpm = value
                if self.heartRateStartBpm == nil { self.heartRateStartBpm = value }
                self.heartRateSum += value
                self.heartRateSampleCount += 1
            }
        }
    }
}
