import XCTest
@testable import ProgressaNative

@MainActor
final class SocialSliceTests: XCTestCase {
    private let session = ProgressaSession(accessToken: "access", refreshToken: "refresh", userId: "me", expiresAt: .distantFuture)
    private let service = FakeSocialService()
    private lazy var cache = SocialCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))

    private func makeModel() -> SocialModel {
        let model = SocialModel(service: service, photos: service, cache: cache)
        model.session = { [session] _ in session }
        model.open(userId: "me")
        return model
    }

    private func post(_ id: String = "post", author: String = "me", photo: String? = nil) -> SocialPost {
        SocialPost(id: id, authorId: author, text: "Hello", visibility: "public", createdAt: Date(timeIntervalSince1970: 1), cursor: "2026-01-01T00:00:00.123456+00:00",
                   authorName: "Name", type: "post", photoPath: photo, likeCount: 0, commentsCount: 0)
    }

    private func comment(_ id: String, parent: String? = nil, author: String = "other") -> SocialComment {
        SocialComment(id: id, postId: "post", userId: author, parentId: parent, text: id, createdAt: Date(timeIntervalSince1970: 2), authorName: "Other", likeCount: 0, isLiked: false)
    }

    // MARK: Saved copy

    func testCacheIsIsolatedByAccountAndMode() throws {
        try cache.save([post()], userId: "me", mode: .following, at: Date(timeIntervalSince1970: 10))
        XCTAssertEqual(cache.load(userId: "me", mode: .following)?.posts, [post()])
        XCTAssertNil(cache.load(userId: "other", mode: .following))
        XCTAssertNil(cache.load(userId: "me", mode: .popular))
    }

    func testOfflineRefreshKeepsSavedFeedWithoutAnAlert() async throws {
        let savedAt = Date(timeIntervalSince1970: 20)
        try cache.save([post()], userId: "me", mode: .following, at: savedAt)
        service.error = URLError(.notConnectedToInternet)
        let model = makeModel()
        await model.refresh()
        XCTAssertEqual(model.posts, [post()])
        XCTAssertEqual(model.syncState, .cached(savedAt))
        XCTAssertNil(model.message)
    }

    func testFeedSavedByAnOlderVersionStillOpens() throws {
        let old = #"{"posts":[{"id":"p","authorId":"a","text":"Hi","visibility":"public","createdAt":"2026-01-01T00:00:00Z","authorName":"A","type":"post","likeCount":1,"commentsCount":0}],"savedAt":"2026-01-01T00:00:00Z"}"#
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let feed = try decoder.decode(CachedFeed.self, from: Data(old.utf8))
        XCTAssertEqual(feed.posts.first?.isLiked, false)
    }

    func testSigningOutRemovesTheSavedFeed() async {
        service.posts = [post()]
        let model = makeModel()
        await model.refresh()
        XCTAssertNotNil(cache.load(userId: "me", mode: .following))
        model.open(userId: nil)
        XCTAssertNil(cache.load(userId: "me", mode: .following))
        XCTAssertTrue(model.posts.isEmpty)
    }

    // MARK: Feed

    func testNextPageStartsAfterTheLastPostAndSkipsDoubles() async {
        service.posts = (0..<SocialPage.posts).map { post("p\($0)") }
        let model = makeModel()
        await model.refresh()
        service.posts = [post("p19"), post("p20")]
        await model.loadMore(after: post("p3")) // not the last row
        XCTAssertEqual(model.posts.count, 20)
        await model.loadMore(after: post("p19"))
        XCTAssertEqual(service.feedCalls.last?.after, "p19")
        XCTAssertEqual(service.feedCalls.last?.offset, 20)
        XCTAssertEqual(model.posts.map(\.id).suffix(2), ["p19", "p20"])
        XCTAssertFalse(model.feed.hasMore)
    }

    func testExpiredSignInIsRenewedOnce() async {
        service.posts = [post()]
        service.failOnce = ProgressaClientError.server(401, "JWT expired")
        let model = makeModel()
        var renewals = 0
        model.session = { [session] renew in if renew { renewals += 1 }; return session }
        await model.refresh()
        XCTAssertEqual(renewals, 1)
        XCTAssertEqual(model.posts.count, 1)
    }

    // MARK: Posts

    func testSharingUploadsThePhotoFirst() async {
        let model = makeModel()
        await model.refresh()
        let shared = await model.createPost(SocialPostDraft(text: " Hi ", visibility: .friends, photo: Data([1]), workoutId: "w"))
        XCTAssertTrue(shared)
        XCTAssertEqual(service.created, ["Hi|friends|me/photo.jpg|w"])
        XCTAssertEqual(model.posts.map(\.id), ["new"])
    }

    func testPhotoOfARefusedPostIsRemovedAndTheReasonIsShown() async {
        service.createError = SocialRefusal(errorDescription: "This workout has no sets to share")
        let model = makeModel()
        let shared = await model.createPost(SocialPostDraft(photo: Data([1])))
        XCTAssertFalse(shared)
        XCTAssertEqual(service.removedPhotos, ["me/photo.jpg"])
        XCTAssertEqual(model.message, "This workout has no sets to share")
    }

    func testAnEmptyOrTooLongDraftCannotBePosted() {
        XCTAssertFalse(SocialPostDraft(text: "  \n").canPost)
        XCTAssertTrue(SocialPostDraft(photo: Data([1])).canPost)
        XCTAssertTrue(SocialPostDraft(text: String(repeating: "a", count: 2000)).canPost)
        XCTAssertFalse(SocialPostDraft(text: String(repeating: "a", count: 2001)).canPost)
    }

    func testOnlyTheAuthorChangesOrDeletesAPost() async {
        let model = makeModel()
        let foreign = post(author: "other")
        let changed = await model.updatePost(foreign, text: "No")
        let deleted = await model.deletePost(foreign)
        XCTAssertFalse(changed); XCTAssertFalse(deleted)
        XCTAssertEqual(service.updateCalls, 0)
    }

    func testDeletingAPostRemovesItsPhoto() async {
        service.posts = [post(photo: "me/photo.jpg")]
        let model = makeModel()
        await model.refresh()
        let deleted = await model.deletePost(model.posts[0])
        XCTAssertTrue(deleted)
        XCTAssertEqual(service.removedPhotos, ["me/photo.jpg"])
        XCTAssertTrue(model.posts.isEmpty)
    }

    func testALikeShowsAtOnceAndGoesBackWhenItFails() async {
        service.posts = [post()]
        let model = makeModel()
        await model.refresh()
        await model.toggleLike("post")
        XCTAssertEqual(model.posts[0].likeCount, 1)
        XCTAssertTrue(model.posts[0].isLiked)
        XCTAssertEqual(service.likeChanges, [true])
        service.error = URLError(.timedOut)
        await model.toggleLike("post")
        XCTAssertEqual(model.posts[0].likeCount, 1)
        XCTAssertTrue(model.posts[0].isLiked)
        XCTAssertNotNil(model.message)
    }

    // MARK: Comments

    func testCommentLikeAndNewComment() async throws {
        service.posts = [post()]; service.commentList = [comment("c1")]
        let model = makeModel()
        await model.refresh()
        await model.loadComments(postId: "post")
        await model.toggleCommentLike(try XCTUnwrap(model.comments["post"]?.first))
        XCTAssertEqual(model.comments["post"]?.first?.likeCount, 1)
        XCTAssertEqual(service.commentLikeChanges, [true])
        let created = await model.createComment(postId: "post", text: " Nice ")
        XCTAssertTrue(created)
        XCTAssertEqual(model.posts[0].commentsCount, 1)
        XCTAssertEqual(service.createdComments, ["Nice|-|-"])
    }

    func testAReplyToAReplyStaysInTheSameThread() async {
        let model = makeModel()
        _ = await model.createComment(postId: "post", text: "a", replyTo: comment("c1"))
        _ = await model.createComment(postId: "post", text: "b", replyTo: comment("c2", parent: "c1"))
        XCTAssertEqual(service.createdComments, ["a|c1|c1", "b|c1|c2"])
    }

    func testRepliesAreShownBelowTheirComment() {
        let list = [comment("a"), comment("b"), comment("a1", parent: "a"), comment("b1", parent: "b"), comment("a2", parent: "a1"), comment("lost", parent: "gone")]
        XCTAssertEqual(list.threaded.map(\.id), ["a", "a1", "a2", "b", "b1", "lost"])
    }

    // MARK: People and safety

    func testFollowingBackMakesFriends() async {
        service.peopleList = [SocialPerson(userId: "other", fullName: "Other", follow: FollowStatus.none, followsMe: .accepted)]
        let model = makeModel()
        let ids = await model.loadPeople(.list(.followers))
        XCTAssertEqual(ids, ["other"])
        await model.toggleFollow(model.people["other"]!)
        XCTAssertEqual(model.people["other"]?.isFriend, true)
        await model.toggleFollow(model.people["other"]!)
        XCTAssertEqual(model.people["other"]?.follow, FollowStatus.none)
        XCTAssertEqual(model.people["other"]?.isFriend, false)
    }

    func testListOfLikesKeepsWhatIsKnownAboutAPerson() async {
        service.peopleList = [SocialPerson(userId: "other", fullName: "Other", follow: .accepted, followsMe: FollowStatus.none)]
        service.likerList = [SocialPerson(userId: "other", fullName: "Other"), SocialPerson(userId: "new", fullName: "New")]
        let model = makeModel()
        _ = await model.loadPeople(.list(.following))
        let ids = await model.loadPeople(.likers(postId: "post"))
        XCTAssertEqual(ids, ["other", "new"])
        XCTAssertEqual(model.people["other"]?.follow, .accepted)
    }

    func testBlockingRemovesEverythingOfThatPerson() async {
        service.posts = [post("theirs", author: "other"), post("mine")]
        service.commentList = [comment("c1"), comment("c2", author: "me")]
        service.peopleList = [SocialPerson(userId: "other", fullName: "Other", follow: .accepted, followsMe: .accepted, isFriend: true)]
        let model = makeModel()
        await model.refresh(); await model.loadComments(postId: "post"); _ = await model.loadPeople(.list(.friends))
        let blocked = await model.setBlocked(true, userId: "other")
        XCTAssertTrue(blocked)
        XCTAssertEqual(model.posts.map(\.id), ["mine"])
        XCTAssertEqual(model.comments["post"]?.map(\.id), ["c2"])
        XCTAssertEqual(model.people["other"]?.isFriend, false)
        XCTAssertEqual(cache.load(userId: "me", mode: .following)?.posts.map(\.id), ["mine"])
    }

    func testABlockThatFailsChangesNothing() async {
        service.posts = [post("theirs", author: "other")]
        let model = makeModel()
        await model.refresh()
        service.error = URLError(.timedOut)
        let blocked = await model.setBlocked(true, userId: "other")
        XCTAssertFalse(blocked)
        XCTAssertEqual(model.posts.count, 1)
        XCTAssertNotNil(model.message)
    }

    // MARK: Links

    func testLinksAndNotificationsOpenTheRightScreen() throws {
        XCTAssertEqual(SocialRoute(url: try XCTUnwrap(URL(string: "progressa://profile/Robin_1"))), .handle("robin_1"))
        XCTAssertNil(SocialRoute(url: try XCTUnwrap(URL(string: "progressa://profile/a%20b"))))
        XCTAssertNil(SocialRoute(url: try XCTUnwrap(URL(string: "https://profile/robin"))))
        XCTAssertNil(SocialRoute(url: try XCTUnwrap(URL(string: "progressa://workout/robin"))))
        XCTAssertEqual(SocialRoute(push: ["notification_id": "n", "type": "comment_reply", "post_id": "p", "comment_id": "c", "actor_id": "a"]), .post("p", commentId: "c"))
        XCTAssertEqual(SocialRoute(push: ["notification_id": "n", "type": "follow_request", "actor_id": "a"]), .person("a"))
        XCTAssertEqual(SocialRoute(push: ["notification_id": "n", "type": "moderation_report"]), .reports)
        XCTAssertNil(SocialRoute(push: ["aps": ["alert": "Rest is over"]]))
    }

    func testMentionsBecomeLinksButEmailAddressesDoNot() {
        let text = SocialText.linked("Hi @robin_1, mail me@example.com or @ab 💪 @Sam")
        XCTAssertEqual(text.runs.compactMap { $0.link?.absoluteString }, ["progressa://profile/robin_1", "progressa://profile/Sam"])
        XCTAssertEqual(String(text.characters), "Hi @robin_1, mail me@example.com or @ab 💪 @Sam")
    }

    func testPostPhotoIsMadeSmaller() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 3200, height: 1600), format: format).pngData { $0.fill(CGRect(x: 0, y: 0, width: 10, height: 10)) }
        let photo = try XCTUnwrap(PostPhoto.jpeg(from: large).flatMap(UIImage.init(data:)))
        XCTAssertEqual(photo.size, CGSize(width: 1600, height: 800))
        XCTAssertNil(PostPhoto.jpeg(from: Data("no".utf8)))
    }
}

private final class FakeSocialService: SocialServing, PostPhotoStoring {
    var posts: [SocialPost] = []
    var commentList: [SocialComment] = []
    var peopleList: [SocialPerson] = []
    var likerList: [SocialPerson] = []
    var error: Error?
    var failOnce: Error?
    var createError: Error?
    var feedCalls: [(after: String?, offset: Int)] = []
    var updateCalls = 0
    var likeChanges: [Bool] = []
    var commentLikeChanges: [Bool] = []
    var createdComments: [String] = []
    var created: [String] = []
    var removedPhotos: [String] = []

    private func check() throws {
        if let failOnce { self.failOnce = nil; throw failOnce }
        if let error { throw error }
    }

    func feed(_ mode: FeedMode, after last: SocialPost?, offset: Int, session: ProgressaSession) async throws -> [SocialPost] { try check(); feedCalls.append((last?.id, offset)); return posts }
    func profilePosts(_ userId: String, after last: SocialPost?, session: ProgressaSession) async throws -> [SocialPost] { try check(); return posts }
    func post(_ id: String, session: ProgressaSession) async throws -> SocialPost? { try check(); return posts.first { $0.id == id } }
    func createPost(text: String, visibility: String, photoPath: String?, workoutId: String?, session: ProgressaSession) async throws -> SocialPost {
        if let createError { throw createError }
        created.append([text, visibility, photoPath ?? "-", workoutId ?? "-"].joined(separator: "|"))
        return SocialPost(id: "new", authorId: session.userId, text: text, visibility: visibility, createdAt: .now, authorName: "Me", type: "post", likeCount: 0, commentsCount: 0)
    }
    func updatePost(id: String, text: String, session: ProgressaSession) async throws { updateCalls += 1; try check() }
    func deletePost(id: String, session: ProgressaSession) async throws { try check() }
    func setPostLiked(_ liked: Bool, postId: String, session: ProgressaSession) async throws { try check(); likeChanges.append(liked) }
    func postLikers(_ postId: String, session: ProgressaSession) async throws -> [SocialPerson] { try check(); return likerList }
    func comments(_ postId: String, after last: SocialComment?, session: ProgressaSession) async throws -> [SocialComment] { try check(); return commentList }
    func createComment(postId: String, text: String, parentId: String?, replyToId: String?, session: ProgressaSession) async throws {
        try check(); createdComments.append([text, parentId ?? "-", replyToId ?? "-"].joined(separator: "|"))
    }
    func updateComment(id: String, text: String, session: ProgressaSession) async throws { try check() }
    func deleteComment(id: String, session: ProgressaSession) async throws { try check() }
    func setCommentLiked(_ liked: Bool, commentId: String, session: ProgressaSession) async throws { try check(); commentLikeChanges.append(liked) }
    func people(_ kind: SocialPeopleKind, query: String?, userId: String?, offset: Int, session: ProgressaSession) async throws -> [SocialPerson] { try check(); return peopleList }
    func profile(userId: String?, handle: String?, session: ProgressaSession) async throws -> SocialProfile? { nil }
    func follow(_ userId: String, session: ProgressaSession) async throws -> FollowStatus { try check(); return .accepted }
    func unfollow(_ userId: String, session: ProgressaSession) async throws { try check() }
    func respondToFollower(_ userId: String, accept: Bool, session: ProgressaSession) async throws { try check() }
    func setBlocked(_ blocked: Bool, userId: String, session: ProgressaSession) async throws { try check() }
    func setMuted(_ muted: Bool, userId: String, session: ProgressaSession) async throws { try check() }
    func report(kind: String, id: String, reason: SocialReportReason, details: String, session: ProgressaSession) async throws { try check() }
    func reports(open: Bool, offset: Int, session: ProgressaSession) async throws -> [SocialReport] { [] }
    func moderate(_ report: SocialReport, hide: Bool, session: ProgressaSession) async throws {}
    func uploadPostPhoto(_ data: Data, session: ProgressaSession) async throws -> String { "\(session.userId)/photo.jpg" }
    func removePostPhoto(_ path: String, session: ProgressaSession) async throws { removedPhotos.append(path) }
}
