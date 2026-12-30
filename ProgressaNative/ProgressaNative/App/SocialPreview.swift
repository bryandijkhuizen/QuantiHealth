#if DEBUG
import SwiftUI
import UIKit

/// The social screens with made-up people and no sign-in or server:
/// `--social-preview <feed|post|friends|requests|profile|private|me|notifications|settings|editor|workout|report|reports|appeal>`,
/// with `--social-empty` for a new user and `--social-offline` for no connection.
struct SocialPreview: View {
    private static let arguments = ProcessInfo.processInfo.arguments
    static var isActive: Bool { arguments.contains("--social-preview") }

    @StateObject private var model: ProgressaModel
    private let screen = UserDefaults.standard.string(forKey: "-social-preview") ?? "feed"

    init() {
        _model = StateObject(wrappedValue: {
            URLProtocol.registerClass(PreviewPhotos.self)
            let data = PreviewSocialData(isEmpty: Self.arguments.contains("--social-empty"), isOffline: Self.arguments.contains("--social-offline"))
            let cache = SocialCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("social-preview-\(UUID().uuidString)"))
            let model = ProgressaModel(
                workoutCache: WorkoutCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("social-preview")),
                social: SocialModel(service: data, photos: data, cache: cache), notifications: ProgressaNotificationModel(service: data, showBadge: { _ in })
            )
            model.session = ProgressaSession(accessToken: "", refreshToken: "", userId: "me", expiresAt: .distantFuture)
            model.profile = ProgressaProfile(userId: "me", fullName: "Sam Example", country: "NL", birthdate: Date(timeIntervalSince1970: 0), profileVisibility: "private", handle: "sam")
            model.workouts = [ProgressaWorkout(id: "push", title: "Push Day", createdAt: .now.addingTimeInterval(-4000), exercises: [
                ProgressaExercise(id: "a", exerciseId: "bench", name: "Bench Press", sets: [ProgressaWorkoutSet(id: "1", weightKg: 80, reps: 8, isWarmup: false)]),
            ], startedAt: .now.addingTimeInterval(-4000), endedAt: .now.addingTimeInterval(-400))]
            return model
        }())
    }

    var body: some View {
        SocialStack { root }
            .socialAlert()
            .task { await model.notifications.start() }
            .environmentObject(model).environmentObject(model.plans).environmentObject(model.analysis)
            .environmentObject(model.social).environmentObject(model.notifications).environmentObject(model.subscription)
    }

    @ViewBuilder private var root: some View {
        switch screen {
        case "post": SocialPostScreen(postId: "p1", commentId: "c3")
        case "friends": SocialFriendsScreen()
        case "requests": SocialPeopleScreen(source: .list(.incoming))
        case "profile": SocialProfileScreen(userId: "robin")
        case "private": SocialProfileScreen(userId: "kim")
        case "me": ProgressaMoreView()
        case "notifications": ProgressaNotificationsView()
        case "settings": ProgressaNotificationSettingsView()
        case "editor": Color.clear.sheet(isPresented: .constant(true)) { SocialPostEditor() }
        case "workout": Color.clear.sheet(isPresented: .constant(true)) { SocialPostEditor(workoutId: "push") }
        case "report": Color.clear.sheet(isPresented: .constant(true)) { SocialReportSheet(target: .user(PreviewSocialData.everyone[1])) }
        case "appeal": Color.clear.sheet(isPresented: .constant(true)) { AppealSheet(notification: PreviewSocialData.decision) }
        case "reports": SocialReportsScreen()
        default: ProgressaFeedView()
        }
    }
}

/// Answers for the photo addresses, with a drawn picture.
private final class PreviewPhotos: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.path.contains("/post-photos/") else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let isSigning = request.httpMethod == "POST"
        let data = isSigning ? Data(#"{"signedURL":"/object/post-photos/photo.jpg?token=preview"}"#.utf8) : Self.picture
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["content-type": isSigning ? "application/json" : "image/jpeg"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static let picture = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).jpegData(withCompressionQuality: 0.8) { context in
        UIColor(red: 0.33, green: 0.28, blue: 0.55, alpha: 1).setFill(); context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        UIColor(red: 0.69, green: 0.64, blue: 0.95, alpha: 1).setFill()
        for x in [110, 170, 590, 650] { context.fill(CGRect(x: x, y: 190, width: 40, height: 220)) }
        context.fill(CGRect(x: 60, y: 285, width: 680, height: 30))
    }
}

private struct PreviewSocialData: SocialServing, PostPhotoStoring, ProgressaNotificationServing {
    var isEmpty = false
    var isOffline = false

    static let everyone = [
        SocialPerson(userId: "me", fullName: "Sam Example", handle: "sam", isPrivate: true, follow: FollowStatus.none, followsMe: FollowStatus.none),
        SocialPerson(userId: "robin", fullName: "Robin Sample", handle: "robin_lifts", follow: .accepted, followsMe: .accepted, isFriend: true),
        SocialPerson(userId: "alex", fullName: "Alex Demo", handle: "alexdemo", follow: .accepted, followsMe: FollowStatus.none),
        SocialPerson(userId: "kim", fullName: "Kim Placeholder-Longlastname", handle: "kim_placeholder", isPrivate: true, follow: .requested, followsMe: FollowStatus.none),
        SocialPerson(userId: "noa", fullName: "Noa Test", handle: "noatest", isPrivate: true, follow: FollowStatus.none, followsMe: .requested),
        SocialPerson(userId: "jo", fullName: "Jo Mock", handle: "jomock", follow: FollowStatus.none, followsMe: .accepted),
    ]
    private func ago(_ minutes: Double) -> Date { .now.addingTimeInterval(-minutes * 60) }
    private func check() throws { if isOffline { throw URLError(.notConnectedToInternet) } }

    private var posts: [SocialPost] {
        func sets(_ weight: Double, _ reps: [Int]) -> [WorkoutShareSet] { reps.map { WorkoutShareSet(weightKg: weight, reps: $0) } }
        let push = WorkoutShareSnapshot(workoutId: "w", workoutTitle: "Push Day", groups: [
            .init(id: "1", exerciseName: "Bench Press", sets: sets(80, [8, 8, 7])), .init(id: "2", exerciseName: "Overhead Press", sets: sets(45, [8, 8])),
            .init(id: "3", exerciseName: "Incline Dumbbell Press", sets: sets(26, [10, 10, 9])), .init(id: "4", exerciseName: "Triceps Pushdown", sets: sets(30, [12, 12])),
        ])
        let run = WorkoutShareSnapshot(workoutId: "r", workoutTitle: "Morning Run", groups: [], activityType: "Running", durationSeconds: 1860, calories: 340, averageHeartRate: 148, maxHeartRate: 171, distanceMeters: 5200)
        return [
            SocialPost(id: "p1", authorId: "robin", text: "New bench PR today! Thanks for the spot @sam 💪", visibility: "friends", createdAt: ago(42), authorName: "Robin Sample", authorHandle: "robin_lifts", type: "workout_share", workoutTitle: "Push Day", workoutShare: push, likeCount: 12, commentsCount: 4, liked: true),
            SocialPost(id: "p2", authorId: "alex", text: "The new rack is in.", visibility: "public", createdAt: ago(300), authorName: "Alex Demo", authorHandle: "alexdemo", type: "post", photoPath: "alex/rack.jpg", likeCount: 1, commentsCount: 0),
            SocialPost(id: "p3", authorId: "me", text: "Deload week. Taking it easy.", visibility: "private", createdAt: ago(1500), authorName: "Sam Example", authorHandle: "sam", type: "post", likeCount: 0, commentsCount: 1, hidden: true),
            SocialPost(id: "p4", authorId: "robin", visibility: "public", createdAt: ago(90_000), authorName: "Robin Sample", authorHandle: "robin_lifts", type: "workout_share", workoutTitle: "Morning Run", workoutShare: run, likeCount: 3, commentsCount: 0),
        ]
    }

    func feed(_ mode: FeedMode, after last: SocialPost?, offset: Int, session: ProgressaSession) async throws -> [SocialPost] { try check(); return isEmpty ? [] : posts }
    func profilePosts(_ userId: String, after last: SocialPost?, session: ProgressaSession) async throws -> [SocialPost] { try check(); return posts.filter { $0.authorId == userId } }
    func post(_ id: String, session: ProgressaSession) async throws -> SocialPost? { try check(); return posts.first { $0.id == id } }
    func createPost(text: String, visibility: String, photoPath: String?, workoutId: String?, session: ProgressaSession) async throws -> SocialPost {
        try check()
        return SocialPost(id: UUID().uuidString, authorId: "me", text: text, visibility: visibility, createdAt: .now, authorName: "Sam Example", authorHandle: "sam", type: "post", photoPath: photoPath, likeCount: 0, commentsCount: 0)
    }
    func updatePost(id: String, text: String, session: ProgressaSession) async throws { try check() }
    func deletePost(id: String, session: ProgressaSession) async throws { try check() }
    func setPostLiked(_ liked: Bool, postId: String, session: ProgressaSession) async throws { try check() }
    func postLikers(_ postId: String, session: ProgressaSession) async throws -> [SocialPerson] { try check(); return Array(Self.everyone[1...3]) }
    func comments(_ postId: String, after last: SocialComment?, session: ProgressaSession) async throws -> [SocialComment] {
        try check()
        func comment(_ id: String, _ person: Int, _ text: String, _ minutes: Double, parent: String? = nil, likes: Int = 0) -> SocialComment {
            let author = Self.everyone[person]
            return SocialComment(id: id, postId: postId, userId: author.id, parentId: parent, text: text, createdAt: ago(minutes), authorName: author.fullName, authorHandle: author.handle, likeCount: likes, isLiked: likes > 1)
        }
        return postId != "p1" ? [] : [comment("c1", 2, "Strong! What is next, 100 kg?", 40, likes: 2), comment("c2", 5, "Great work", 35),
                                      comment("c3", 1, "@alexdemo that is the plan, before the summer if my shoulder stays happy.", 30, parent: "c1"), comment("c4", 0, "Any time!", 12)]
    }
    func createComment(postId: String, text: String, parentId: String?, replyToId: String?, session: ProgressaSession) async throws { try check() }
    func updateComment(id: String, text: String, session: ProgressaSession) async throws { try check() }
    func deleteComment(id: String, session: ProgressaSession) async throws { try check() }
    func setCommentLiked(_ liked: Bool, commentId: String, session: ProgressaSession) async throws { try check() }

    func people(_ kind: SocialPeopleKind, query: String?, userId: String?, offset: Int, session: ProgressaSession) async throws -> [SocialPerson] {
        try check()
        guard !isEmpty else { return [] }
        let all = Self.everyone
        switch kind {
        case .incoming: return [all[4]]
        case .outgoing: return [all[3]]
        case .friends: return [all[1]]
        case .suggestions: return [all[5]]
        case .search: return all.filter { $0.fullName.localizedCaseInsensitiveContains(query ?? "") }
        case .blocked, .muted: return []
        case .followers, .following: return Array(all[0...2])
        }
    }
    func profile(userId: String?, handle: String?, session: ProgressaSession) async throws -> SocialProfile? {
        try check()
        return Self.everyone.first { $0.id == userId || (handle != nil && $0.handle == handle) }
            .map { SocialProfile(person: $0, canView: !$0.isPrivate || $0.id == "me", followers: 128, following: 87) }
    }
    func follow(_ userId: String, session: ProgressaSession) async throws -> FollowStatus { try check(); return .accepted }
    func unfollow(_ userId: String, session: ProgressaSession) async throws { try check() }
    func respondToFollower(_ userId: String, accept: Bool, session: ProgressaSession) async throws { try check() }
    func setBlocked(_ blocked: Bool, userId: String, session: ProgressaSession) async throws { try check() }
    func setMuted(_ muted: Bool, userId: String, session: ProgressaSession) async throws { try check() }
    func report(kind: String, id: String, reason: SocialReportReason, details: String, session: ProgressaSession) async throws { try check() }
    func reports(open: Bool, offset: Int, session: ProgressaSession) async throws -> [SocialReport] {
        try check()
        guard open, !isEmpty else { return [] }
        return [
            SocialReport(kind: "comment", targetId: "1", status: "open", latestAt: ago(20), count: 2, reasons: ["harassment", "other"], details: ["Keeps doing this under every post."], reportedText: "You will never lift that, give up.", currentText: "Edited text", isGone: false, userId: "jo", userName: "Jo Mock", userHandle: "jomock"),
            SocialReport(kind: "user", targetId: "2", status: "open", latestAt: ago(600), count: 1, reasons: ["spam"], details: [], isGone: false, userId: "alex", userName: "Alex Demo", userHandle: "alexdemo"),
        ]
    }
    func moderate(_ report: SocialReport, hide: Bool, session: ProgressaSession) async throws { try check() }

    func uploadPostPhoto(_ data: Data, session: ProgressaSession) async throws -> String { try check(); return "me/new.jpg" }
    func removePostPhoto(_ path: String, session: ProgressaSession) async throws {}

    static let decision = ProgressaNotification(
        id: "6", actorId: nil, type: "moderation_hidden", postId: "p1", commentId: nil,
        message: "Your post was hidden. Reason: spam or misleading. You can ask us to look again.", createdAt: .now, canAppeal: true
    )

    func appeal(notification: ProgressaNotification, text: String, session: ProgressaSession) async throws { try check() }
    func list(after last: ProgressaNotification?, session: ProgressaSession) async throws -> [ProgressaNotification] {
        try check()
        guard !isEmpty else { return [] }
        func item(_ id: String, _ person: Int?, _ type: String, _ message: String, _ minutes: Double, preview: String? = nil, read: Bool = false) -> ProgressaNotification {
            let actor = person.map { Self.everyone[$0] }
            return ProgressaNotification(id: id, actorId: actor?.id, type: type, postId: type.hasPrefix("follow") || actor == nil ? nil : "p1", commentId: nil, message: message, preview: preview, createdAt: ago(minutes), readAt: read ? .now : nil, actorName: actor?.fullName, actorHandle: actor?.handle)
        }
        return [Self.decision, item("7", nil, "report_handled", "Thank you for your report. We looked at the comment and hid it.", 3),
                item("1", 4, "follow_request", "wants to follow you", 5), item("2", 1, "mention", "mentioned you in a post", 42, preview: "New bench PR today! Thanks for the spot @sam 💪"),
                item("3", nil, "moderation_report", "New report to review", 90), item("4", 2, "comment_reply", "replied to your comment", 400, preview: "Same time tomorrow?", read: true),
                item("5", 5, "follow_accepted", "started following you", 3000, read: true)]
    }
    func markRead(ids: [String]?, session: ProgressaSession) async throws -> Int { ids == nil ? 0 : 2 }
    func status(session: ProgressaSession) async throws -> SocialStatus { try check(); return isEmpty ? .init() : .init(unread: 3, requests: 1, isModerator: true, openReports: 2) }
    func respond(notification: ProgressaNotification, accept: Bool, session: ProgressaSession) async throws { try check() }
    func preferences(session: ProgressaSession) async throws -> ProgressaNotificationPreferences { try check(); return .init() }
    func save(_ value: ProgressaNotificationPreferences, session: ProgressaSession) async throws { try check() }
    func registerDevice(token: String, environment: String, session: ProgressaSession) async throws {}
    func unregisterDevice(token: String, session: ProgressaSession) async throws {}
}
#endif
