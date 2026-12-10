import SwiftUI

@main
struct QuantivitaNativeApp: App {
    @StateObject private var model = AppModel()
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
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(QuantivitaAppearance.color(accentColor))
                .preferredColorScheme(QuantivitaAppearance.scheme(appearanceMode))
                .task { await model.bootstrap() }
                .onOpenURL { model.handle(url: $0) }
        }
    }
}
