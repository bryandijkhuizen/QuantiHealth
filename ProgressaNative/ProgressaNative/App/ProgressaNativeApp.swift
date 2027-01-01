import SwiftUI

@main
struct ProgressaNativeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor private var delegate: ProgressaAppDelegate
    @StateObject private var model = ProgressaNativeApp.sharedModel
    @StateObject private var ads = ProgressaNativeApp.makeAds()
    @AppStorage("progressa.theme") private var theme = ProgressaThemeMode.system.rawValue
    @AppStorage("progressa.accent") private var accent = ProgressaAccent.presets[0].id

    /// One for the whole app: iOS can start it for the Apple Watch without showing a screen.
    static let sharedModel = makeModel()

    private static func makeModel() -> ProgressaModel {
        #if DEBUG
        if LiveWorkoutPreview.isActive { return LiveWorkoutPreview.makeModel() }
        #endif
        return ProgressaModel(live: LiveWorkoutModel(watch: PhoneWatchLink(transport: WatchConnectivityTransport.shared)))
    }

    private static func makeAds() -> AdModel {
        #if DEBUG
        return AdModel(service: AdPreview.service)
        #else
        return AdModel()
        #endif
    }

    init() {
        PGAppearance.apply(accent: ProgressaAccent.preset(for: UserDefaults.standard.string(forKey: "progressa.accent") ?? ""))
    }

    var body: some Scene {
        WindowGroup {
            root
                .environmentObject(model)
                .environmentObject(model.plans)
                .environmentObject(model.analysis)
                .environmentObject(model.social)
                .environmentObject(model.notifications)
                .task(id: model.session?.userId) { await model.strava.refresh() }
                .task(id: model.session?.userId) { await PushNotifications.shared.refresh(); await model.notifications.start() }
                .environmentObject(model.subscription)
                .environmentObject(ads)
                .environment(\.pgAccent, ProgressaAccent.preset(for: accent))
                .tint(ProgressaAccent.preset(for: accent).text)
                .preferredColorScheme(ProgressaThemeMode(rawValue: theme)?.colorScheme)
                .task {
                    #if DEBUG
                    if LiveWorkoutPreview.isActive { return await LiveWorkoutPreview.start(model) }
                    if AnalysisPreview.isActive || ProPreview.isActive || SocialPreview.isActive { return }
                    #endif
                    model.subscription.start()
                    if ProgressaRootView.isWorkoutPreview {
                        #if DEBUG
                        let workout = ProgressaWorkout(
                            id: "preview", title: "Push Day", createdAt: .now.addingTimeInterval(-1260),
                            exercises: [ProgressaExercise(id: "bench", name: "Bench Press", sets: [
                                ProgressaWorkoutSet(id: "one", weightKg: 60, reps: 10, isWarmup: false),
                                ProgressaWorkoutSet(id: "two", weightKg: 65, reps: 8, isWarmup: false)
                            ])], startedAt: .now.addingTimeInterval(-1260)
                        )
                        model.workouts = [workout]
                        model.workoutRoute = workout.id
                        #endif
                    } else { await model.bootstrap() }
                }
                .onOpenURL { model.handle(url: $0) }
                .onContinueUserActivity(WatchHandoff.activity) { _ in
                    model.workoutRoute = model.activeWorkout?.id
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active { Task { await model.refreshWorkouts(); await model.live.cameToFront(); await model.plans.sync() }; Task { await model.notifications.refreshStatus(); await PushNotifications.shared.refresh() }; Task { await model.subscription.refresh() }; Task { await model.strava.refresh() } }
                }
        }
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        if ProPreview.isActive { ProPreview() } else if AnalysisPreview.isActive { AnalysisPreview() } else if SocialPreview.isActive { SocialPreview() } else { ProgressaRootView() }
        #else
        ProgressaRootView()
        #endif
    }
}

final class ProgressaAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if DEBUG
        // The tests bring their own watch.
        if (LiveWorkoutPreview.isActive && !LiveWorkoutPreview.usesWatch) || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return true }
        #endif
        _ = ProgressaNativeApp.sharedModel
        WatchConnectivityTransport.shared.activate()
        PushNotifications.shared.activate(ProgressaNativeApp.sharedModel)
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushNotifications.shared.received(deviceToken)
    }
}
