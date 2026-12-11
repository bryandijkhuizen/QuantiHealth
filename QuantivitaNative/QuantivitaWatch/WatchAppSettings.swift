import Foundation

/// Dec 11 handoff part 3 — settings shared between the watch's Menu (28b) and the iPhone's
/// You › Apple Watch, applied directly in the watch's Log set (31) and the rest timer. RIR's
/// Crown step stays fixed at 0.5 (not in the mockup's "Crown step" row, which only lists a
/// kg-step and a reps-step).
enum WatchWeightUnit: String, Codable, CaseIterable, Identifiable {
    case kg, lb
    var id: String { rawValue }
    var title: String { rawValue }

    func displayValue(fromKg kg: Double) -> Double { self == .kg ? kg : kg * 2.2046226218 }
    func toKg(_ value: Double) -> Double { self == .kg ? value : value / 2.2046226218 }
}

struct WatchAppSettings: Codable, Equatable {
    var weightUnit: WatchWeightUnit = .kg
    var crownStepKg: Double = 2.5
    var crownStepReps: Double = 1
    var restTimerSeconds: Double = 90
    var restTimerHapticEnabled: Bool = true
    var hapticsEnabled: Bool = true
    var autoStartRestAfterSaveSet: Bool = false

    static let contextKey = "watchAppSettings"
    static let userDefaultsKey = "watchAppSettings.v1"

    var asContextValue: [String: Any] {
        guard let data = try? JSONEncoder().encode(self), let json = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        return [Self.contextKey: json]
    }

    static func decode(from context: [String: Any]) -> WatchAppSettings? {
        guard let json = context[contextKey], let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(WatchAppSettings.self, from: data)
    }
}

/// Narrows WorkoutLinkMessenger to just what the settings store needs, so the store is
/// unit-testable with a fake instead of a real WCSession (which `WCSession.isSupported()`
/// reports as unavailable in a plain unit-test host anyway).
protocol WatchAppSettingsSyncing: AnyObject {
    var onSettingsChanged: ((WatchAppSettings) -> Void)? { get set }
    func sendSettings(_ settings: WatchAppSettings)
}

/// One instance lives on each platform (watch app, iPhone app), each backed by its own
/// UserDefaults, kept in sync via the shared last-value-wins application-context channel —
/// same transport WatchSessionSnapshot already uses. Whichever side changes a value writes it
/// locally AND sends it; the other side's `onSettingsChanged` decodes and adopts it.
@MainActor
final class WatchAppSettingsStore: ObservableObject {
    @Published private(set) var settings: WatchAppSettings
    @Published private(set) var lastSyncedAt: Date?

    private let defaults: UserDefaults
    private let messenger: WatchAppSettingsSyncing

    init(defaults: UserDefaults = .standard, messenger: WatchAppSettingsSyncing = WorkoutLinkMessenger.shared) {
        self.defaults = defaults
        self.messenger = messenger
        if let data = defaults.data(forKey: WatchAppSettings.userDefaultsKey),
           let decoded = try? JSONDecoder().decode(WatchAppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = WatchAppSettings()
        }
        messenger.onSettingsChanged = { [weak self] updated in
            Task { @MainActor in self?.adopt(updated, markSynced: true) }
        }
    }

    func update(_ change: (inout WatchAppSettings) -> Void) {
        var updated = settings
        change(&updated)
        adopt(updated, markSynced: false)
        messenger.sendSettings(updated)
        lastSyncedAt = Date()
    }

    /// The "Sync with iPhone" row's explicit tap — re-sends the current value so the other
    /// side picks it up even if an earlier delivery was missed. updateApplicationContext only
    /// guarantees the latest value arrives once the counterpart is reachable, not every
    /// intermediate one, so a deliberate nudge is a legitimate action, not a no-op.
    func syncNow() {
        messenger.sendSettings(settings)
        lastSyncedAt = Date()
    }

    private func adopt(_ updated: WatchAppSettings, markSynced: Bool) {
        guard updated != settings else { return }
        settings = updated
        if let data = try? JSONEncoder().encode(updated) { defaults.set(data, forKey: WatchAppSettings.userDefaultsKey) }
        if markSynced { lastSyncedAt = Date() }
    }
}
