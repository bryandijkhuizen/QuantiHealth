import SwiftUI
import WatchKit
import HealthKit

/// Handles the watch being launched remotely by the iPhone's
/// HKHealthStore.startWatchApp(with:) call: watchOS delivers the workout configuration
/// here instead of a normal scene launch, so this is where the real session starts.
final class QuantivitaWatchDelegate: NSObject, WKApplicationDelegate {
    static let manager = WatchWorkoutManager()

    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in
            guard !Self.manager.isActive else { return }
            // The iPhone sends this over WorkoutLinkMessenger around the same time it calls
            // startWatchApp(with:) — HKWorkoutConfiguration itself carries no app metadata.
            // If it hasn't arrived yet, fall back to a fresh id so the workout still saves;
            // this is the one race this feature needs verifying on real hardware.
            let externalId = WorkoutLinkMessenger.shared.lastKnownContext["externalId"] as? String ?? UUID().uuidString
            Self.manager.start(activityType: workoutConfiguration.activityType, externalId: externalId)
        }
    }
}

@main
struct QuantivitaWatchApp: App {
    @WKApplicationDelegateAdaptor(QuantivitaWatchDelegate.self) private var appDelegate
    @StateObject private var settingsStore = WatchAppSettingsStore()

    init() {
        // Same reasoning as the iPhone side: activate WCSession as early as possible so
        // the externalId sent by the iPhone has the best chance of already being in
        // lastKnownContext by the time handle(_:) fires.
        _ = WorkoutLinkMessenger.shared
    }

    var body: some Scene {
        WindowGroup {
            WatchWorkoutView()
                .environmentObject(QuantivitaWatchDelegate.manager)
                .environmentObject(settingsStore)
        }
    }
}
