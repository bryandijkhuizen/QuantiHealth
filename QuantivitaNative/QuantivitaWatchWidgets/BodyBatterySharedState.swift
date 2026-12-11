import Foundation

/// What the Smart Stack widget and circular complication (Deel C screen 34) show. A widget
/// extension runs as its own separate process — it can't reach WatchWorkoutManager's
/// in-memory `snapshot` directly — so the watch app writes this into an App Group-shared
/// UserDefaults suite whenever that snapshot changes, and the widget's TimelineProvider
/// reads it back. Compiled into both the QuantivitaWatch and QuantivitaWatchWidgetsExtension
/// targets (see both targets' Sources build phase).
struct BodyBatterySharedState: Codable, Equatable {
    var bodyBatteryPercent: Int
    var tip: String
    var nextWorkoutLabel: String?

    static let appGroupId = "group.com.bryandijkh.quantivita"
    private static let key = "bodyBatterySharedState"

    static func load() -> BodyBatterySharedState? {
        guard let data = UserDefaults(suiteName: appGroupId)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(BodyBatterySharedState.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: Self.appGroupId)?.set(data, forKey: Self.key)
    }
}
