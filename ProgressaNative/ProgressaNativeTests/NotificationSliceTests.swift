import XCTest
@testable import ProgressaNative

@MainActor
final class NotificationSliceTests: XCTestCase {
    private let service = NotificationServiceFake()
    private var badges: [Int] = []

    private func makeModel() -> ProgressaNotificationModel {
        let model = ProgressaNotificationModel(service: service, showBadge: { [weak self] in self?.badges.append($0) })
        model.session = { _ in Self.session }
        model.open(userId: "user-1")
        return model
    }

    func testRefreshLoadsInboxAndBadge() async {
        service.notifications = [Self.notification()]; service.storedStatus = SocialStatus(unread: 1, requests: 2)
        let model = makeModel()
        await model.refresh()
        XCTAssertEqual(model.notifications.map(\.id), ["notification-1"])
        XCTAssertEqual(model.status.requests, 2)
        XCTAssertEqual(badges.last, 1)
    }

    func testMarkReadUpdatesInboxServiceAndBadge() async {
        service.notifications = [Self.notification()]; service.storedStatus = SocialStatus(unread: 1)
        let model = makeModel()
        await model.refresh()
        await model.markRead(["notification-1"])
        XCTAssertNotNil(model.notifications[0].readAt)
        XCTAssertEqual(service.markedReadIDs, ["notification-1"])
        XCTAssertEqual(model.status.unread, 0)
        XCTAssertEqual(badges.last, 0)
    }

    func testRespondRemovesFollowRequestAndSendsDecision() async {
        service.notifications = [Self.notification(type: "follow_request")]
        let model = makeModel()
        await model.refresh()
        await model.respond(model.notifications[0], accept: true)
        XCTAssertTrue(model.notifications.isEmpty)
        XCTAssertEqual(service.responses.first?.0, "notification-1")
        XCTAssertEqual(service.responses.first?.1, true)
    }

    func testAskingToLookAgainIsShownOnlyOnceItWasSent() async {
        var decision = Self.notification(type: "moderation_hidden"); decision.canAppeal = true
        service.notifications = [decision]
        let model = makeModel()
        await model.refresh()
        service.error = URLError(.timedOut)
        let failed = await model.appeal(model.notifications[0], text: "It was a joke")
        XCTAssertNotNil(failed)
        XCTAssertNil(model.notifications[0].appealedAt)
        service.error = nil
        let sent = await model.appeal(model.notifications[0], text: "It was a joke")
        XCTAssertNil(sent)
        XCTAssertNotNil(model.notifications[0].appealedAt)
        XCTAssertEqual(service.appeals, ["It was a joke"])
    }

    func testOurOwnMessagesLeadToThePostOrNowhere() {
        XCTAssertEqual(SocialRoute(notificationType: "moderation_hidden", postId: "p", commentId: nil, actorId: nil), .post("p"))
        XCTAssertNil(SocialRoute(notificationType: "report_handled", postId: nil, commentId: nil, actorId: nil))
    }

    func testASwitchIsSavedAtOnceAndGoesBackWhenThatFails() async {
        service.storedPreferences.likes = false
        let model = makeModel()
        await model.loadPreferences()
        XCTAssertFalse(model.preferences.likes)
        await model.set(\.mentions, false)
        XCTAssertEqual(service.savedPreferences?.mentions, false)
        XCTAssertEqual(service.savedPreferences?.likes, false)
        service.error = URLError(.timedOut)
        await model.set(\.likes, true)
        XCTAssertFalse(model.preferences.likes)
        XCTAssertNotNil(model.message)
    }

    func testPhoneIsRegisteredForWhoIsSignedInAndForgottenAfter() async {
        let model = makeModel()
        await model.received(token: "abc", environment: "sandbox")
        XCTAssertTrue(service.devices.contains("abc|sandbox|user-1"))
        let gone = expectation(description: "unregistered")
        service.onUnregister = { gone.fulfill() }
        model.signingOut(Self.session)
        model.open(userId: nil)
        await fulfillment(of: [gone], timeout: 2)
        XCTAssertEqual(badges.last, 0)
        XCTAssertEqual(model.status, SocialStatus())
    }

    private static let session = ProgressaSession(accessToken: "access", refreshToken: "refresh", userId: "user-1", expiresAt: .distantFuture, email: "user@example.com")

    private static func notification(type: String = "post_like") -> ProgressaNotification {
        .init(id: "notification-1", actorId: "actor-1", type: type, postId: "post-1", commentId: nil, message: "liked your post", createdAt: .now, readAt: nil,
              actorName: "Alex", actorHandle: "alex", actorAvatarPath: nil)
    }
}

private final class NotificationServiceFake: ProgressaNotificationServing {
    var notifications: [ProgressaNotification] = []
    var storedStatus = SocialStatus()
    var storedPreferences = ProgressaNotificationPreferences()
    var markedReadIDs: [String] = []
    var responses: [(String, Bool)] = []
    var savedPreferences: ProgressaNotificationPreferences?
    var devices: [String] = []
    var appeals: [String] = []
    var onUnregister: () -> Void = {}
    var error: Error?

    func list(after last: ProgressaNotification?, session: ProgressaSession) async throws -> [ProgressaNotification] { notifications }
    func markRead(ids: [String]?, session: ProgressaSession) async throws -> Int { markedReadIDs += ids ?? []; storedStatus.unread = 0; return 0 }
    func status(session: ProgressaSession) async throws -> SocialStatus { storedStatus }
    func respond(notification: ProgressaNotification, accept: Bool, session: ProgressaSession) async throws { responses.append((notification.id, accept)) }
    func appeal(notification: ProgressaNotification, text: String, session: ProgressaSession) async throws { if let error { throw error }; appeals.append(text) }
    func preferences(session: ProgressaSession) async throws -> ProgressaNotificationPreferences { storedPreferences }
    func save(_ value: ProgressaNotificationPreferences, session: ProgressaSession) async throws { if let error { throw error }; savedPreferences = value }
    func registerDevice(token: String, environment: String, session: ProgressaSession) async throws { devices.append("\(token)|\(environment)|\(session.userId)") }
    func unregisterDevice(token: String, session: ProgressaSession) async throws { onUnregister() }
}
