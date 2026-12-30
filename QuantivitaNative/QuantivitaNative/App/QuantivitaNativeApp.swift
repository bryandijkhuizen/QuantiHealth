import SwiftUI
import UIKit

/// Registers the HealthKit workout observer and BGTask handler during launch — HealthKit
/// background delivery and BGTaskScheduler both require that, including background launches
/// where no UI scene is ever created.
final class QuantivitaAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        HealthWorkoutSync.shared.start()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        HealthWorkoutSync.shared.handleBackgroundSessionEvents(identifier: identifier, completion: completionHandler)
    }
}

@main
struct QuantivitaNativeApp: App {
    @UIApplicationDelegateAdaptor(QuantivitaAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = AppModel()
    @StateObject private var watchSettingsStore = WatchAppSettingsStore()
    @AppStorage("appearanceMode") private var appearanceMode = "system"

    init() {
        // Activates WCSession and registers the mirroring start handler right at launch,
        // not lazily on first "Start workout" tap — WCSession.isPaired/isWatchAppInstalled
        // are unreliable until activation (asynchronous) has actually completed, so doing
        // this lazily made the watch look unreachable and silently fall back to the
        // iPhone-only path even with a paired, installed watch.
        _ = WorkoutLinkMessenger.shared
        _ = PhoneWorkoutMirroringService.shared
        _ = PhoneMindMirroringService.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(watchSettingsStore)
                .tint(RDColor.primaryText)
                .preferredColorScheme(QuantivitaAppearance.scheme(appearanceMode))
                .task { await model.bootstrap() }
                .onOpenURL { model.handle(url: $0) }
                // Deel C Handoff: the watch's Pause/End screen publishes this while a
                // workout is active (see WatchActiveScreen's .userActivity), so tapping the
                // Handoff banner on the iPhone's lock screen/app switcher lands here.
                .onContinueUserActivity("com.quantivita.activeWorkout") { _ in model.handleContinuedActivity() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                HealthWorkoutSync.shared.syncSoon(trigger: .foreground)
                Task { await model.catchUpWithHealth() }
                Task { await model.retryMissingStravaEnrichment() }
                Task { await model.refreshIfDayChanged() }
            }
        }
    }
}
