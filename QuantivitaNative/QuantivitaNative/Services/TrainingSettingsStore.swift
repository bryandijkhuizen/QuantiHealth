import Foundation

/// Local, non-HealthKit training settings — today just the user's own FTP, used to turn a
/// Strava-enriched ride's Normalized Power into Intensity Factor/TSS (StravaMetricsCalculator).
/// Same plain-UserDefaults pattern as MindSettingsStore — no reason for anything heavier
/// for a single value.
final class TrainingSettingsStore {
    static let shared = TrainingSettingsStore()

    private let defaults: UserDefaults
    private let ftpKey = "training.ftpWatts"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// nil when the user hasn't set one — callers fall back to Strava's own FTP (from
    /// GET /integrations/strava/athlete) rather than guessing.
    var ftpWatts: Double? {
        get {
            let stored = defaults.double(forKey: ftpKey)
            return stored > 0 ? stored : nil
        }
        set {
            if let newValue, newValue > 0 { defaults.set(newValue, forKey: ftpKey) }
            else { defaults.removeObject(forKey: ftpKey) }
        }
    }
}
