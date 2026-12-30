import HealthKit
import SwiftUI
import UserNotifications
import WatchKit

@main
struct ProgressaWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView(model: delegate.model, rest: delegate.model.rest)
                .tint(WatchColor.accent)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { delegate.model.cameToFront() } }
    }
}

@MainActor
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    let model = WatchAppDelegate.makeModel()

    private static func makeModel() -> WatchSessionModel {
        #if DEBUG
        if WatchPreview.isActive { return WatchPreview.makeModel() }
        #endif
        let alerts = WatchRestAlerts()
        let model = WatchSessionModel(transport: WatchConnectivityTransport.shared, recorder: WatchHealthRecorder(), alerts: alerts)
        alerts.isAwake = { [weak model] in model?.recording != nil }
        model.haptic = { [weak model] in if model?.settings.hapticsEnabled == true { WKInterfaceDevice.current().play(.success) } }
        return model
    }

    func applicationDidFinishLaunching() {
        #if DEBUG
        if WatchPreview.isActive { return WatchPreview.start(model) }
        #endif
        WatchConnectivityTransport.shared.activate()
        Task { await model.launched() }
    }

    /// The phone started a workout.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) { Task { await model.launchedByPhone() } }

    /// `launched` picks the recording up again; watchOS only has to start the app.
    func handleActiveWorkoutRecovery() {}

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        Task {
            // Time for what the phone sent to arrive and be saved.
            try? await Task.sleep(for: .seconds(2))
            backgroundTasks.forEach { $0.setTaskCompletedWithSnapshot(false) }
        }
    }
}

/// The end of a rest: a tap on the wrist. A notification only when the app can be asleep, because
/// without a recording watchOS suspends it.
@MainActor
final class WatchRestAlerts: RestAlerting {
    var isAwake: () -> Bool = { false }
    private static let identifier = "progressa.rest"
    private var scheduling: Task<Void, Never>?

    func schedule(at date: Date) {
        let earlier = scheduling
        earlier?.cancel()
        guard !isAwake() else { return }
        scheduling = Task {
            await earlier?.value
            let center = UNUserNotificationCenter.current()
            guard !Task.isCancelled, (try? await center.requestAuthorization(options: [.alert, .sound])) == true, !Task.isCancelled, date > .now else { return }
            let content = UNMutableNotificationContent()
            content.title = "Rest is over"
            content.body = "Time for your next set."
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: content,
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)))
            if Task.isCancelled { center.removePendingNotificationRequests(withIdentifiers: [Self.identifier]) }
        }
    }

    func cancel() {
        scheduling?.cancel()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }

    func playInApp() { WKInterfaceDevice.current().play(.notification) }
}
