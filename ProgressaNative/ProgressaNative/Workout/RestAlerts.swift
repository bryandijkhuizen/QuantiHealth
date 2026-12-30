import UIKit
import UserNotifications

/// The iPhone's rest alert: a vibration in the app, a notification when the app is not in front.
/// iOS does not show the notification while Progressa is open.
@MainActor
final class RestAlerts: RestAlerting {
    private static let identifier = "progressa.rest"
    private var scheduling: Task<Void, Never>?
    /// The Apple Watch taps the wrist, and iOS would show this notification there as well.
    private let isLeftToWatch: () -> Bool

    init(isLeftToWatch: @escaping () -> Bool = { false }) { self.isLeftToWatch = isLeftToWatch }

    func schedule(at date: Date) {
        // One after the other: a cancelled request must not take away the one that replaced it.
        let earlier = scheduling
        earlier?.cancel()
        guard !isLeftToWatch() else { return }
        scheduling = Task {
            await earlier?.value
            guard !Task.isCancelled else { return }
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true, !Task.isCancelled else { return }
            let wait = date.timeIntervalSinceNow
            guard wait > 0 else { return }
            let content = UNMutableNotificationContent()
            content.title = "Rest is over"
            content.body = "Time for your next set."
            content.sound = .default
            try? await center.add(UNNotificationRequest(
                identifier: Self.identifier, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
            ))
            // Stopped while the request was being added.
            if Task.isCancelled { center.removePendingNotificationRequests(withIdentifiers: [Self.identifier]) }
        }
    }

    func cancel() {
        scheduling?.cancel()
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
    }

    func playInApp() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}
