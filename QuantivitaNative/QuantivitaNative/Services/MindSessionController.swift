import Foundation

/// Drives one active Mindfulness session end-to-end: starting the Watch (or a local-only
/// timer), pause/resume, minimize-with-resume-bar (same UserDefaults-snapshot pattern as
/// ActiveWorkoutSession), ending/discarding, and handing the finished MindSession to the
/// summary screen. A singleton (like PhoneWorkoutMirroringService) rather than a
/// screen-owned @StateObject, because it must keep running after the session screen is
/// minimized — i.e. popped off the nav stack while the session itself is still live.
@MainActor
final class MindSessionController: ObservableObject {
    static let shared = MindSessionController()

    @Published var isActive = false
    @Published var config = MindSessionConfig(type: .meditate, duration: .tenMin, sound: .silence, intervalBell: .off, recordWithWatch: true)
    @Published var startedAt = Date()
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isPaused = false
    @Published var isRecordingOnWatch = false
    /// Set once end() actually saves — MindSummaryScreen reads this and clears it on dismiss.
    @Published var lastFinishedSession: MindSession?
    /// Set when a session ended under the 1-minute minimum — a short in-app message instead
    /// of navigating to the summary screen (§4 "Voortijdig stoppen").
    @Published var discardedTooShortMessage: String?

    private var externalId = UUID().uuidString
    private var timer: Timer?
    private var pausedAt: Date?
    private var totalPausedDuration: TimeInterval = 0

    private static let snapshotKey = "mind.activeSession.snapshot"

    private struct Snapshot: Codable {
        let externalId: String
        let config: MindSessionConfig
        let startedAt: Date
        let totalPausedDuration: TimeInterval
        let pausedAt: Date?
        let isRecordingOnWatch: Bool
    }

    var remainingSeconds: TimeInterval? {
        guard let total = config.duration.seconds else { return nil }
        return max(0, total - elapsedSeconds)
    }

    /// Whether a session left running survives even a cold app relaunch, mirroring
    /// ActiveWorkoutSession.hasPersistedSession() — minimizing itself never needs this (the
    /// singleton stays alive for that), but a kill-and-relaunch mid-session otherwise loses
    /// the resume bar entirely.
    static func hasPersistedSession() -> Bool {
        UserDefaults.standard.data(forKey: snapshotKey) != nil
    }

    static func persistedSummary() -> (type: MindSessionType, startedAt: Date)? {
        guard let data = UserDefaults.standard.data(forKey: snapshotKey),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
        return (snapshot.config.type, snapshot.startedAt)
    }

    func resumeIfNeeded() {
        guard !isActive, let data = UserDefaults.standard.data(forKey: Self.snapshotKey),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        externalId = snapshot.externalId
        config = snapshot.config
        startedAt = snapshot.startedAt
        totalPausedDuration = snapshot.totalPausedDuration
        pausedAt = snapshot.pausedAt
        isPaused = snapshot.pausedAt != nil
        isRecordingOnWatch = snapshot.isRecordingOnWatch
        isActive = true
        startTimer()
    }

    private func persist() {
        guard isActive else { return }
        let snapshot = Snapshot(
            externalId: externalId, config: config, startedAt: startedAt,
            totalPausedDuration: totalPausedDuration, pausedAt: pausedAt, isRecordingOnWatch: isRecordingOnWatch
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: Self.snapshotKey)
    }

    /// Starts a brand-new session. Requests Mind's HealthKit authorization lazily, right
    /// here, the first time it's actually needed (§7) — not at app launch.
    func start(config: MindSessionConfig) async {
        guard !isActive else { return }
        self.config = config
        self.externalId = UUID().uuidString
        self.startedAt = Date()
        self.totalPausedDuration = 0
        self.pausedAt = nil
        self.isPaused = false
        self.lastFinishedSession = nil
        self.discardedTooShortMessage = nil
        MindSettingsStore.shared.saveLastConfig(config)

        do {
            try await MindKitService.shared.requestAuthorizationIfNeeded()
        } catch {
            // Mirrors PhoneWorkoutMirroringService: never blocks the session on a permission
            // failure — the user still gets their timer/breathing exercise even if nothing
            // can be saved to Health afterwards.
        }

        isActive = true
        if config.recordWithWatch {
            isRecordingOnWatch = await PhoneMindMirroringService.shared.start(type: config.type, externalId: externalId)
        }
        persist()
        startTimer()
    }

    func pause() {
        guard isActive, !isPaused else { return }
        isPaused = true
        pausedAt = Date()
        if isRecordingOnWatch { PhoneMindMirroringService.shared.pause() }
        persist()
    }

    func resume() {
        guard isActive, isPaused, let pausedAt else { return }
        totalPausedDuration += Date().timeIntervalSince(pausedAt)
        self.pausedAt = nil
        isPaused = false
        if isRecordingOnWatch { PhoneMindMirroringService.shared.resume() }
        persist()
    }

    /// Ends the session: saves it (watch or local path) when it ran at least the minimum
    /// duration, otherwise discards without saving and sets `discardedTooShortMessage`
    /// instead (§4). Always clears `isActive`/the persisted snapshot either way.
    func end() async {
        guard isActive else { return }
        let elapsed = currentElapsedSeconds()
        let endDate = Date()

        guard MindSessionRules.shouldSave(elapsedSeconds: elapsed) else {
            if isRecordingOnWatch { await PhoneMindMirroringService.shared.discard() }
            discardedTooShortMessage = "Session too short to save (under 1 minute)."
            finishLocalState()
            return
        }

        var session = MindSession(
            id: externalId, externalId: externalId, type: config.type,
            startedAt: startedAt, endedAt: endDate, config: config,
            heartRateStartBpm: nil, heartRateEndBpm: nil, heartRateAvgBpm: nil,
            guidedBreathCount: config.type == .calmDown ? MindBreathingCalculator.state(atElapsed: elapsed).completedBreaths : nil,
            savedToHealth: false, checkIn: nil
        )

        if isRecordingOnWatch {
            await PhoneMindMirroringService.shared.finish()
            // Best-effort wait for the Watch's own WatchMindSessionSavedEvent relay (same race
            // as PhoneWorkoutMirroringService's summaryMetadata handoff) — the sample itself is
            // already saved on the Watch regardless of whether this arrives in time.
            let stats = await waitForWatchStats(timeout: 2.5)
            session.heartRateStartBpm = stats?.heartRateStartBpm
            session.heartRateEndBpm = stats?.heartRateEndBpm
            session.heartRateAvgBpm = stats?.heartRateAvgBpm
            session.guidedBreathCount = stats?.guidedBreathCount ?? session.guidedBreathCount
            session.savedToHealth = true
        } else {
            do {
                _ = try await MindKitService.shared.saveMindfulSession(
                    type: config.type, start: startedAt, end: endDate, externalId: externalId
                )
                session.savedToHealth = true
            } catch {
                session.savedToHealth = false
            }
        }

        MindSettingsStore.shared.recordSession(session)
        lastFinishedSession = session
        finishLocalState()
    }

    private func waitForWatchStats(timeout: TimeInterval) async -> WatchMindSessionSavedEvent? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let stats = PhoneMindMirroringService.shared.lastSavedStats, stats.externalId == externalId {
                return stats
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return nil
    }

    private func finishLocalState() {
        isActive = false
        isPaused = false
        isRecordingOnWatch = false
        stopTimer()
        PhoneMindMirroringService.shared.reset()
        UserDefaults.standard.removeObject(forKey: Self.snapshotKey)
    }

    private func currentElapsedSeconds() -> TimeInterval {
        let pausedSoFar = totalPausedDuration + (pausedAt.map { Date().timeIntervalSince($0) } ?? 0)
        return max(0, Date().timeIntervalSince(startedAt) - pausedSoFar)
    }

    private func startTimer() {
        timer?.invalidate()
        elapsedSeconds = currentElapsedSeconds()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isActive, !self.isPaused else { return }
                self.elapsedSeconds = self.currentElapsedSeconds()
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
