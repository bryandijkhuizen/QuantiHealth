import Foundation

/// Local, non-HealthKit state for Mindfulness: the daily goal, each session type's
/// last-chosen setup (docs/design/mind/PROMPT.md §3 "Laatst gekozen instellingen per type
/// onthouden"), a short rolling history of Quantivita's own sessions (for
/// MindMomentDeduplicator to enrich HealthKit rows with heart rate before HK round-trips),
/// and the pre-iOS-18 check-in fallback. Same plain-UserDefaults pattern as
/// `recordWithAppleWatch`/`accentColor` elsewhere in the app — no reason for anything
/// heavier for a handful of small values.
final class MindSettingsStore {
    static let shared = MindSettingsStore()

    private let defaults: UserDefaults
    private let dailyGoalKey = "mind.dailyGoalMinutes"
    private let historyKey = "mind.localSessionHistory"
    private let localCheckInsKey = "mind.localCheckIns"
    private let historyLimit = 30

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var dailyGoalMinutes: Int {
        get {
            let stored = defaults.integer(forKey: dailyGoalKey)
            return stored > 0 ? stored : 10
        }
        set { defaults.set(newValue, forKey: dailyGoalKey) }
    }

    private func configKey(for type: MindSessionType) -> String { "mind.lastConfig.\(type.rawValue)" }

    func lastConfig(for type: MindSessionType) -> MindSessionConfig? {
        guard let data = defaults.data(forKey: configKey(for: type)) else { return nil }
        return try? JSONDecoder().decode(MindSessionConfig.self, from: data)
    }

    func lastOrDefaultConfig(for type: MindSessionType) -> MindSessionConfig {
        lastConfig(for: type) ?? MindSessionConfig.defaultConfig(for: type)
    }

    func saveLastConfig(_ config: MindSessionConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        defaults.set(data, forKey: configKey(for: config.type))
    }

    /// Most recent sessions first. Only the last `historyLimit` are kept — this is an
    /// enrichment cache for rows HealthKit hasn't reflected back yet, not a system of record.
    func recentSessions() -> [MindSession] {
        guard let data = defaults.data(forKey: historyKey),
              let sessions = try? JSONDecoder().decode([MindSession].self, from: data) else { return [] }
        return sessions
    }

    func recordSession(_ session: MindSession) {
        var sessions = recentSessions()
        sessions.removeAll { $0.externalId == session.externalId }
        sessions.insert(session, at: 0)
        if sessions.count > historyLimit { sessions.removeLast(sessions.count - historyLimit) }
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        defaults.set(data, forKey: historyKey)
    }

    /// Pre-iOS-18 (or a failed HKStateOfMind write) check-ins, keyed by the session's
    /// externalId — docs/design/mind/PROMPT.md §5 "op oudere versies alleen in onze eigen
    /// opslag".
    func localCheckIns() -> [String: MindCheckIn] {
        guard let data = defaults.data(forKey: localCheckInsKey),
              let checkIns = try? JSONDecoder().decode([String: MindCheckIn].self, from: data) else { return [:] }
        return checkIns
    }

    func saveLocalCheckIn(_ checkIn: MindCheckIn, forExternalId externalId: String) {
        var all = localCheckIns()
        all[externalId] = checkIn
        guard let data = try? JSONEncoder().encode(all) else { return }
        defaults.set(data, forKey: localCheckInsKey)
    }
}
