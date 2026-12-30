import Foundation
import UserNotifications

/// The inbox, the badges and which phone gets push messages.
@MainActor
final class ProgressaNotificationModel: ObservableObject {
    @Published private(set) var notifications: [ProgressaNotification] = []
    @Published private(set) var status = SocialStatus()
    @Published var preferences = ProgressaNotificationPreferences()
    @Published private(set) var preferencesLoaded = false
    @Published private(set) var hasMore = false
    @Published private(set) var isLoading = false
    @Published var message: String?

    /// A usable sign-in; `true` asks for a new token after the server refused the current one.
    var session: (Bool) async -> ProgressaSession? = { _ in nil }

    private(set) var userId: String?
    private let service: any ProgressaNotificationServing
    private let showBadge: (Int) -> Void
    private var device: (token: String, environment: String)?
    private var isLoadingMore = false

    init(service: any ProgressaNotificationServing = ProgressaNotificationService(),
         showBadge: @escaping (Int) -> Void = { UNUserNotificationCenter.current().setBadgeCount($0) }) {
        self.service = service
        self.showBadge = showBadge
    }

    /// Called on every change of user.
    func open(userId next: String?) {
        guard next != userId else { return }
        userId = next
        notifications = []; status = SocialStatus(); preferences = .init(); preferencesLoaded = false; hasMore = false; message = nil
    }

    /// Called by the app once someone is signed in.
    func start() async {
        await registerDevice()
        await refreshStatus()
    }

    // MARK: Inbox

    func refreshStatus() async {
        guard let userId, let value = try? await call({ try await self.service.status(session: $0) }), self.userId == userId else { return }
        if status != value { status = value }
        showBadge(value.unread) // also when it was right here: a push may have set another number
    }

    func refresh() async {
        guard let userId else { return }
        isLoading = true; defer { isLoading = false }
        do {
            let page = try await call { try await self.service.list(after: nil, session: $0) }
            guard self.userId == userId else { return }
            notifications = page
            hasMore = page.count == ProgressaNotificationService.pageSize
        } catch { show(error, "Notifications could not be loaded.") }
        await refreshStatus()
    }

    /// Call it for every row that appears; it only works for the last one.
    func loadMore(after value: ProgressaNotification) async {
        guard hasMore, value.id == notifications.last?.id, !isLoadingMore else { return }
        isLoadingMore = true; defer { isLoadingMore = false }
        guard let page = try? await call({ try await self.service.list(after: value, session: $0) }), notifications.last?.id == value.id else { return }
        notifications += page
        hasMore = page.count == ProgressaNotificationService.pageSize
    }

    /// Nil marks everything.
    func markRead(_ ids: [String]?) async {
        for index in notifications.indices where notifications[index].isUnread && ids?.contains(notifications[index].id) != false { notifications[index].readAt = .now }
        do {
            status.unread = try await call { try await self.service.markRead(ids: ids, session: $0) }
            showBadge(status.unread)
        } catch { await refresh() }
    }

    func respond(_ value: ProgressaNotification, accept: Bool) async {
        notifications.removeAll { $0.id == value.id }
        do { try await call { try await self.service.respond(notification: value, accept: accept, session: $0) }; await refreshStatus() }
        catch { show(error, "The follow request could not be answered."); await refresh() }
    }

    /// Returns what went wrong, for the sheet that is open; nil when it was sent.
    func appeal(_ value: ProgressaNotification, text: String) async -> String? {
        do {
            try await call { try await self.service.appeal(notification: value, text: text, session: $0) }
            if let index = notifications.firstIndex(where: { $0.id == value.id }) { notifications[index].appealedAt = .now }
            return nil
        } catch { return "Your message could not be sent. Check your connection and try again." }
    }

    // MARK: Settings

    func loadPreferences() async {
        do { preferences = try await call { try await self.service.preferences(session: $0) }; preferencesLoaded = true }
        catch { show(error, "Your settings could not be loaded.") }
    }

    /// Saves one switch at once; it goes back when that fails.
    func set(_ key: WritableKeyPath<ProgressaNotificationPreferences, Bool>, _ isOn: Bool) async {
        preferences[keyPath: key] = isOn
        let value = preferences
        do { try await call { try await self.service.save(value, session: $0) } }
        catch { preferences[keyPath: key] = !isOn; show(error, "This setting could not be saved.") }
    }

    // MARK: Push

    func received(token: String, environment: String) async {
        device = (token, environment)
        await registerDevice()
    }

    private func registerDevice() async {
        guard let device, userId != nil else { return }
        try? await call { try await self.service.registerDevice(token: device.token, environment: device.environment, session: $0) }
    }

    /// Before signing out, while the sign-in still works.
    func signingOut(_ session: ProgressaSession) {
        showBadge(0)
        guard let token = device?.token else { return }
        device = nil
        Task { [service] in try? await service.unregisterDevice(token: token, session: session) }
    }

    private func call<Result>(_ work: @escaping (ProgressaSession) async throws -> Result) async throws -> Result {
        guard let userId, let current = await session(false), current.userId == userId else { throw URLError(.userAuthenticationRequired) }
        do { return try await work(current) } catch let ProgressaClientError.server(code, message) where code == 401 {
            guard let renewed = await session(true), renewed.userId == userId else { throw ProgressaClientError.server(code, message) }
            return try await work(renewed)
        }
    }

    private func show(_ error: Error, _ text: String) {
        if !(error is CancellationError), (error as? URLError)?.code != .cancelled { message = text }
    }
}
