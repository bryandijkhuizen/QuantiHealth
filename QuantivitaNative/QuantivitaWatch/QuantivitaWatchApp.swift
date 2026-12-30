import SwiftUI
import WatchKit
import HealthKit

/// Handles the watch being launched remotely by the iPhone's
/// HKHealthStore.startWatchApp(with:) call, which only a mindful session uses: watchOS delivers
/// the workout configuration here instead of a normal scene launch.
final class QuantivitaWatchDelegate: NSObject, WKApplicationDelegate {
    static let home = WatchHomeModel()
    static let leftover = WatchLeftoverWorkout()
    static let mindManager = WatchMindManager()

    /// watchOS relaunched the app while a session was running.
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in Self.leftover.recoverIfNeeded() }
    }

    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        guard workoutConfiguration.activityType == .mindAndBody else { return }
        Task { @MainActor in
            // The iPhone sends this over WorkoutLinkMessenger around the same time it calls
            // startWatchApp(with:) — HKWorkoutConfiguration itself carries no app metadata.
            // If it hasn't arrived yet, fall back to a fresh id so the session still saves;
            // this is the one race this feature needs verifying on real hardware.
            let externalId = WorkoutLinkMessenger.shared.lastKnownContext["externalId"] as? String ?? UUID().uuidString
            guard !Self.mindManager.isActive else { return }
            let typeRaw = WorkoutLinkMessenger.shared.lastKnownContext["mindType"] as? String
            let type = typeRaw.flatMap { MindSessionType(rawValue: $0) } ?? .meditate
            Self.mindManager.start(type: type, externalId: externalId)
        }
    }
}

@main
struct QuantivitaWatchApp: App {
    @WKApplicationDelegateAdaptor(QuantivitaWatchDelegate.self) private var appDelegate

    init() {
        // Same reasoning as the iPhone side: activate WCSession as early as possible so
        // the externalId sent by the iPhone has the best chance of already being in
        // lastKnownContext by the time handle(_:) fires.
        _ = WorkoutLinkMessenger.shared
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(QuantivitaWatchDelegate.home)
                .environmentObject(QuantivitaWatchDelegate.leftover)
                .environmentObject(QuantivitaWatchDelegate.mindManager)
        }
    }
}
