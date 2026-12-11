import SwiftUI

@main
struct QuantivitaNativeApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var watchSettingsStore = WatchAppSettingsStore()
    @AppStorage("appearanceMode") private var appearanceMode = "system"
    @AppStorage("accentColor") private var accentColor = "violet"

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
                .tint(QuantivitaAppearance.color(accentColor))
                .preferredColorScheme(QuantivitaAppearance.scheme(appearanceMode))
                .task { await model.bootstrap() }
                .onOpenURL { model.handle(url: $0) }
                // Deel C Handoff: the watch's Pause/End screen publishes this while a
                // workout is active (see WatchActiveScreen's .userActivity), so tapping the
                // Handoff banner on the iPhone's lock screen/app switcher lands here.
                .onContinueUserActivity("com.quantivita.activeWorkout") { _ in model.handleContinuedActivity() }
        }
    }
}
