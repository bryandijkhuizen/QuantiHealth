import UIKit
import UserNotifications

/// Push messages about friends, posts and comments. The server decides who gets one; this asks for
/// permission, tells the server about this phone and opens what was tapped.
@MainActor
final class PushNotifications: NSObject, ObservableObject {
    static let shared = PushNotifications()

    @Published private(set) var permission: UNAuthorizationStatus = .notDetermined
    private weak var model: ProgressaModel?

    #if DEBUG
    private static let environment = "sandbox"
    #else
    private static let environment = "production"
    #endif

    func activate(_ model: ProgressaModel) {
        self.model = model
        UNUserNotificationCenter.current().delegate = self
    }

    /// Apple can give this phone a new address at any time, so ask for it on every launch.
    func refresh() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if permission == .authorized, model?.session != nil { UIApplication.shared.registerForRemoteNotifications() }
    }

    func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refresh()
    }

    func received(_ token: Data) {
        let text = token.map { String(format: "%02x", $0) }.joined()
        Task { await model?.notifications.received(token: text, environment: Self.environment) }
    }

    fileprivate func open(_ route: SocialRoute, notificationId: String) {
        guard let model else { return }
        model.socialRoute = route
        Task { await model.notifications.markRead([notificationId]) }
    }

    fileprivate func arrived() { Task { await model?.notifications.refreshStatus() } }
}

extension PushNotifications: UNUserNotificationCenterDelegate {
    /// Our own reminders stay silent while the app is open, as before; only a push is shown.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        guard notification.request.trigger is UNPushNotificationTrigger else { return completionHandler([]) }
        Task { @MainActor in self.arrived() }
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let push = response.notification.request.content.userInfo
        let route = SocialRoute(push: push), id = push["notification_id"] as? String
        DispatchQueue.main.async {
            if let route, let id { MainActor.assumeIsolated { self.open(route, notificationId: id) } }
            completionHandler()
        }
    }
}
