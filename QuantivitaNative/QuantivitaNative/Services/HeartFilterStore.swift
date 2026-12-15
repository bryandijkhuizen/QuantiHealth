import Foundation

/// Local, non-HealthKit persistence for the Heart details feature's shared period/filter
/// state (§6/§7 of the brief: both "blijven bewaard tussen schermen en na herstart") — same
/// plain-UserDefaults pattern as `MindSettingsStore`/`TrainingSettingsStore`. Each Heart
/// screen reads this once (on appear) into its own local `@State` and writes back on change,
/// rather than a live `ObservableObject` shared across screens — only one Heart screen is
/// ever on screen at a time (they're pushed, not shown side by side), so there's nothing to
/// keep in sync live.
final class HeartFilterStore {
    static let shared = HeartFilterStore()

    private let defaults: UserDefaults
    private let filterKey = "heart.filterState"
    private let periodKey = "heart.period"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var filter: HeartFilterState {
        get {
            guard let data = defaults.data(forKey: filterKey), let decoded = try? JSONDecoder().decode(HeartFilterState.self, from: data) else { return .default }
            return decoded
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: filterKey)
        }
    }

    var period: HeartPeriod {
        get {
            guard let raw = defaults.string(forKey: periodKey), let period = HeartPeriod(rawValue: raw) else { return .day }
            return period
        }
        set { defaults.set(newValue.rawValue, forKey: periodKey) }
    }
}
