import Foundation

/// What the iPhone Home Screen and Lock Screen widgets show: today's Body Battery, recovery,
/// stress and energy. A widget extension is a separate process that can't read AppModel, so
/// the app writes this into the App Group's UserDefaults whenever today's scores change and
/// the widgets read it back (the same pattern as the watch's BodyBatterySharedState).
/// Compiled into both the app and the QuantivitaLiveActivity extension.
struct VitalsWidgetState: Codable, Equatable {
    struct Stress: Codable, Equatable {
        var score: Int
        /// StressLevel's raw value (rest, low, medium, high) and its label.
        var level: String
        var label: String
    }

    var updatedAt: Date
    /// nil = not enough sleep or heart data for a score; the widget shows an empty ring.
    var bodyBattery: Int?
    var bodyBatteryTitle: String?
    var recovery: Int?
    var recoveryLabel: String?
    /// nil = not measured yet today.
    var stress: Stress?
    /// nil = Apple Health has no value for today.
    var activeEnergyKcal: Double?
    var restingEnergyKcal: Double?

    var totalEnergyKcal: Double? {
        guard activeEnergyKcal != nil || restingEnergyKcal != nil else { return nil }
        return (activeEnergyKcal ?? 0) + (restingEnergyKcal ?? 0)
    }

    /// All values are for the day they were written. After midnight they are yesterday's, and
    /// the widgets show their empty state until the app has refreshed.
    func isCurrent(at now: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(updatedAt, inSameDayAs: now)
    }

    /// The same values, ignoring when they were written.
    func hasSameValues(as other: VitalsWidgetState) -> Bool {
        var copy = other
        copy.updatedAt = updatedAt
        return self == copy
    }

    /// Scores without enough data behind them and energy totals of zero become nil, like the
    /// "No data" and "—" cells on Health > Today.
    static func make(
        updatedAt: Date, hasEnoughRecoveryData: Bool,
        bodyBattery: Int, bodyBatteryTitle: String, recovery: Int, recoveryLabel: String,
        stress: Stress?, activeEnergyKcal: Double, restingEnergyKcal: Double
    ) -> VitalsWidgetState {
        VitalsWidgetState(
            updatedAt: updatedAt,
            bodyBattery: hasEnoughRecoveryData ? bodyBattery : nil,
            bodyBatteryTitle: hasEnoughRecoveryData ? bodyBatteryTitle : nil,
            recovery: hasEnoughRecoveryData ? recovery : nil,
            recoveryLabel: hasEnoughRecoveryData && !recoveryLabel.isEmpty ? recoveryLabel : nil,
            stress: stress,
            activeEnergyKcal: activeEnergyKcal > 0 ? activeEnergyKcal : nil,
            restingEnergyKcal: restingEnergyKcal > 0 ? restingEnergyKcal : nil
        )
    }

    // MARK: - App Group storage

    static let appGroupId = "group.com.bryandijkh.quantivita"
    private static let key = "vitalsWidgetState"

    static func load(from defaults: UserDefaults? = UserDefaults(suiteName: appGroupId)) -> VitalsWidgetState? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(VitalsWidgetState.self, from: data)
    }

    func save(to defaults: UserDefaults? = UserDefaults(suiteName: appGroupId)) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults?.set(data, forKey: Self.key)
    }
}
