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
    @AppStorage("appearanceMode") private var appearanceMode = "system"

    init() {
        // Activates WCSession and registers the mirroring start handler right at launch,
        // not lazily — WCSession.isPaired/isWatchAppInstalled are unreliable until activation
        // (asynchronous) has actually completed, and a mindful session started on the watch can
        // attach at any moment.
        _ = WorkoutLinkMessenger.shared
        _ = PhoneMindMirroringService.shared
        _ = TrainingHandoff.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(RDColor.primaryText)
                .preferredColorScheme(QuantivitaAppearance.scheme(appearanceMode))
                .task { await model.bootstrap() }
                .onOpenURL { model.handle(url: $0) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                HealthWorkoutSync.shared.syncSoon(trigger: .foreground)
                Task { await model.catchUpWithHealth() }
                Task { await model.retryMissingStravaEnrichment() }
                Task { await model.refreshIfDayChanged() }
                Task { await model.loadVitaApps() }
            }
        }
    }
}
