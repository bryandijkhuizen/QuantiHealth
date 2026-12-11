import XCTest
@testable import QuantivitaNative

/// Covers WatchAppSettings' own encode/decode and WatchAppSettingsStore's update/sync logic —
/// the only part of dec11 handoff part 3 (watch menu) that is pure, non-SwiftUI logic. The
/// Crown-step/weight-unit/haptics/auto-rest wiring in WatchLogSetScreen and WatchMenuScreen is
/// a direct passthrough to `settingsStore.settings.*` (see those files), so it has no separate
/// logic to unit test beyond what's covered here; it's verified by a simulator run instead
/// (see the part 3 report), same as WorkoutEditSession.save()'s disclosure in part 2.
@MainActor
final class WatchAppSettingsTests: XCTestCase {
    func testDefaultsMatchTheMockup() {
        let settings = WatchAppSettings()
        XCTAssertEqual(settings.weightUnit, .kg)
        XCTAssertEqual(settings.crownStepKg, 2.5)
        XCTAssertEqual(settings.crownStepReps, 1)
        XCTAssertEqual(settings.restTimerSeconds, 90)
        XCTAssertTrue(settings.restTimerHapticEnabled)
        XCTAssertTrue(settings.hapticsEnabled)
        XCTAssertFalse(settings.autoStartRestAfterSaveSet)
    }

    func testEncodeThenDecodeRoundTrips() {
        var settings = WatchAppSettings()
        settings.weightUnit = .lb
        settings.crownStepKg = 5
        settings.crownStepReps = 2
        settings.restTimerSeconds = 120
        settings.hapticsEnabled = false
        settings.autoStartRestAfterSaveSet = true

        let context = settings.asContextValue
        let decoded = WatchAppSettings.decode(from: context)
        XCTAssertEqual(decoded, settings)
    }

    func testDecodeFailsOnAContextWithNoSettingsKey() {
        XCTAssertNil(WatchAppSettings.decode(from: ["somethingElse": 1]))
    }

    func testWeightUnitConversionRoundTrips() {
        XCTAssertEqual(WatchWeightUnit.kg.displayValue(fromKg: 100), 100)
        XCTAssertEqual(WatchWeightUnit.lb.displayValue(fromKg: 100), 220.46226218, accuracy: 0.001)
        XCTAssertEqual(WatchWeightUnit.lb.toKg(WatchWeightUnit.lb.displayValue(fromKg: 100)), 100, accuracy: 0.0001)
    }

    // MARK: - Store

    /// Records what was sent and lets the test fire the other side's delivery directly,
    /// standing in for a live WCSession.
    private final class FakeSyncing: WatchAppSettingsSyncing {
        var onSettingsChanged: ((WatchAppSettings) -> Void)?
        var sent: [WatchAppSettings] = []
        func sendSettings(_ settings: WatchAppSettings) { sent.append(settings) }
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "WatchAppSettingsTests.\(UUID().uuidString)")!
    }

    func testStoreStartsWithDefaultsWhenNothingIsSaved() {
        let store = WatchAppSettingsStore(defaults: freshDefaults(), messenger: FakeSyncing())
        XCTAssertEqual(store.settings, WatchAppSettings())
        XCTAssertNil(store.lastSyncedAt)
    }

    func testUpdatePersistsLocallyAndSendsTheNewValue() {
        let defaults = freshDefaults()
        let syncing = FakeSyncing()
        let store = WatchAppSettingsStore(defaults: defaults, messenger: syncing)

        store.update { $0.crownStepKg = 5 }

        XCTAssertEqual(store.settings.crownStepKg, 5)
        XCTAssertEqual(syncing.sent.last?.crownStepKg, 5)
        XCTAssertNotNil(store.lastSyncedAt)

        // A fresh store reading the same defaults picks up the persisted value.
        let reopened = WatchAppSettingsStore(defaults: defaults, messenger: FakeSyncing())
        XCTAssertEqual(reopened.settings.crownStepKg, 5)
    }

    /// Scenario (a) from the dec11 part 3 spec: change a setting on one side → visible on the
    /// other — exercised here as two in-memory stores exchanging context dictionaries
    /// directly, without a live WatchConnectivity session, exactly as the plan called for.
    func testTwoStoresStaySyncedThroughTheirOwnSyncingObjects() async {
        let watchSyncing = FakeSyncing()
        let phoneSyncing = FakeSyncing()
        let watchStore = WatchAppSettingsStore(defaults: freshDefaults(), messenger: watchSyncing)
        let phoneStore = WatchAppSettingsStore(defaults: freshDefaults(), messenger: phoneSyncing)

        // Each assertion below manually relays the last value one fake "sent" (what a real
        // WCSession application-context delivery would otherwise do) into the other side's
        // onSettingsChanged. The store adopts it inside `Task { @MainActor in ... }` (needed
        // in production since WCSessionDelegate callbacks aren't guaranteed to land on the
        // main thread), so a yield is needed before the adoption is guaranteed visible.
        watchStore.update { settings in
            settings.weightUnit = .lb
            settings.autoStartRestAfterSaveSet = true
        }
        if let sent = watchSyncing.sent.last { phoneSyncing.onSettingsChanged?(sent) }
        await Task.yield()
        XCTAssertEqual(phoneStore.settings.weightUnit, .lb)
        XCTAssertTrue(phoneStore.settings.autoStartRestAfterSaveSet)

        phoneStore.update { $0.restTimerSeconds = 150 }
        if let sent = phoneSyncing.sent.last { watchSyncing.onSettingsChanged?(sent) }
        await Task.yield()
        XCTAssertEqual(watchStore.settings.restTimerSeconds, 150)
    }

    func testSyncNowResendsTheCurrentValueWithoutChangingIt() {
        let syncing = FakeSyncing()
        let store = WatchAppSettingsStore(defaults: freshDefaults(), messenger: syncing)
        store.update { $0.crownStepReps = 2 }
        let beforeCount = syncing.sent.count

        store.syncNow()

        XCTAssertEqual(syncing.sent.count, beforeCount + 1)
        XCTAssertEqual(syncing.sent.last?.crownStepReps, 2)
        XCTAssertEqual(store.settings.crownStepReps, 2)
    }

    func testAdoptingAnIdenticalIncomingValueDoesNotClobberLastSyncedAt() async {
        let syncing = FakeSyncing()
        let store = WatchAppSettingsStore(defaults: freshDefaults(), messenger: syncing)
        store.update { $0.crownStepKg = 7.5 }
        let syncedAt = store.lastSyncedAt

        // Same settings arriving again (e.g. a redundant context delivery) shouldn't bump
        // lastSyncedAt or publish a redundant change.
        syncing.onSettingsChanged?(store.settings)
        await Task.yield()
        XCTAssertEqual(store.lastSyncedAt, syncedAt)
    }
}
