import Foundation

/// Posts and people for every screen of the social part. A post or person is kept once, so a like or
/// a follow shows everywhere at the same time. The rules themselves are in the database.
@MainActor
final class SocialModel: ObservableObject {
    /// A list that grows while scrolling.
    struct Page: Equatable {
        var ids: [String] = []
        var hasMore = false
        var isLoaded = false
    }

    @Published private(set) var mode: FeedMode = .following
    @Published private(set) var syncState: FeedSyncState = .idle
    @Published private(set) var feed = Page()
    @Published private(set) var profileFeeds: [String: Page] = [:]
    @Published private(set) var comments: [String: [SocialComment]] = [:]
    @Published private(set) var moreComments: Set<String> = []
    @Published private(set) var people: [String: SocialPerson] = [:]
    @Published private(set) var isLoading = false
    @Published var message: String?
    /// Open sheets show the message themselves; behind them it would not be visible.
    @Published var openSheets = 0
    @Published private var store: [String: SocialPost] = [:]

    /// A usable sign-in; `true` asks for a new token after the server refused the current one.
    var session: (Bool) async -> ProgressaSession? = { _ in nil }
    /// Something changed that the badges count, such as an answered follow request.
    var onStatusChange: () -> Void = {}

    private(set) var userId: String?
    private let service: any SocialServing
    private let photos: any PostPhotoStoring
    private let cache: SocialCache
    private var isLoadingMore = false

    init(service: any SocialServing = SocialClient(), photos: any PostPhotoStoring = ProgressaAvatarService.shared, cache: SocialCache = SocialCache()) {
        self.service = service
        self.photos = photos
        self.cache = cache
    }

    // MARK: Whose feed

    /// Called on every change of user. Posts of others do not stay behind on the phone.
    func open(userId next: String?) {
        guard next != userId else { return }
        if let userId { cache.clear(userId: userId) }
        userId = next
        store = [:]; feed = Page(); profileFeeds = [:]; comments = [:]; moreComments = []; people = [:]
        mode = .following; syncState = .idle; message = nil
        loadCache()
    }

    var posts: [SocialPost] { posts(in: feed) }
    func posts(of userId: String) -> [SocialPost] { posts(in: profileFeeds[userId] ?? Page()) }
    func post(_ id: String) -> SocialPost? { store[id] }
    func isMine(_ post: SocialPost) -> Bool { post.authorId == userId }

    private func posts(in page: Page) -> [SocialPost] { page.ids.compactMap { store[$0] } }

    // MARK: Feed

    func select(_ next: FeedMode) async {
        guard mode != next else { return }
        mode = next
        feed = Page(); syncState = .idle
        loadCache()
        await refresh()
    }

    func refresh() async {
        guard let userId else { return }
        let mode = mode
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await call { try await self.service.feed(mode, after: nil, offset: 0, session: $0) }
            guard self.userId == userId, self.mode == mode else { return }
            keep(fresh)
            feed = Page(ids: fresh.map(\.id), hasMore: fresh.count == SocialPage.posts, isLoaded: true)
            syncState = .fresh(.now)
            saveCache()
        } catch {
            guard !Self.isCancelled(error), self.userId == userId, self.mode == mode else { return }
            feed.isLoaded = true
            syncState = .cached(cache.load(userId: userId, mode: mode)?.savedAt)
            if !(error is URLError) || posts.isEmpty { message = Self.text(error, or: "The feed could not be loaded. Check your connection and try again.") }
        }
    }

    /// Call it for every row that appears; it only works for the last one.
    func loadMore(after post: SocialPost) async {
        guard feed.hasMore, post.id == feed.ids.last, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let mode = mode, shown = feed.ids
        guard let next = try? await call({ try await self.service.feed(mode, after: post, offset: shown.count, session: $0) }),
              self.mode == mode, feed.ids == shown else { return }
        keep(next)
        feed.ids += next.map(\.id).filter { !shown.contains($0) }
        feed.hasMore = next.count == SocialPage.posts
    }

    // MARK: Posts

    /// Gets one post, for a notification or to see the newest numbers. False when it is gone.
    func loadPost(_ id: String) async -> Bool {
        do {
            guard let post = try await call({ try await self.service.post(id, session: $0) }) else { forget(postId: id); return false }
            store[id] = post
            return true
        } catch {
            show(error, or: "The post could not be loaded.")
            return store[id] != nil
        }
    }

    func createPost(_ draft: SocialPostDraft) async -> Bool {
        guard draft.canPost else { return false }
        do {
            let post = try await call { session in
                let path: String? = if let photo = draft.photo { try await self.photos.uploadPostPhoto(photo, session: session) } else { nil }
                do {
                    return try await self.service.createPost(
                        text: draft.cleanText, visibility: draft.visibility.rawValue, photoPath: path, workoutId: draft.workoutId, session: session
                    )
                } catch {
                    if let path { try? await self.photos.removePostPhoto(path, session: session) }
                    throw error
                }
            }
            store[post.id] = post
            if mode != .popular { feed.ids.insert(post.id, at: 0) }
            if profileFeeds[post.authorId] != nil { profileFeeds[post.authorId]?.ids.insert(post.id, at: 0) }
            saveCache()
            return true
        } catch { show(error, or: "The post could not be shared. Check your connection and try again."); return false }
    }

    func updatePost(_ post: SocialPost, text: String) async -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isMine(post), !clean.isEmpty || post.hasAttachment else { return false }
        do {
            try await call { try await self.service.updatePost(id: post.id, text: clean, session: $0) }
            store[post.id]?.text = clean.isEmpty ? nil : clean
            saveCache()
            return true
        } catch { show(error, or: "The post could not be changed. Check your connection and try again."); return false }
    }

    func deletePost(_ post: SocialPost) async -> Bool {
        guard isMine(post) else { return false }
        do {
            try await call { session in
                try await self.service.deletePost(id: post.id, session: session)
                if let path = post.photoPath { try? await self.photos.removePostPhoto(path, session: session) }
            }
            forget(postId: post.id)
            return true
        } catch { show(error, or: "The post could not be deleted. Check your connection and try again."); return false }
    }

    func toggleLike(_ id: String) async {
        guard let post = store[id] else { return }
        let liked = !post.isLiked
        setLike(liked, postId: id)
        do { try await call { try await self.service.setPostLiked(liked, postId: id, session: $0) } }
        catch { setLike(!liked, postId: id); show(error, or: "The like could not be saved.") }
    }

    private func setLike(_ liked: Bool, postId: String) {
        guard let post = store[postId], post.isLiked != liked else { return }
        store[postId]?.liked = liked
        store[postId]?.likeCount = max(0, post.likeCount + (liked ? 1 : -1))
    }

    // MARK: Comments

    func loadComments(postId: String) async {
        do {
            let page = try await call { try await self.service.comments(postId, after: nil, session: $0) }
            comments[postId] = page
            setMoreComments(postId, page.count == SocialPage.comments)
        } catch { show(error, or: "The comments could not be loaded.") }
    }

    func loadMoreComments(postId: String) async {
        guard let shown = comments[postId], let last = shown.last, moreComments.contains(postId) else { return }
        do {
            let page = try await call { try await self.service.comments(postId, after: last, session: $0) }
            guard comments[postId]?.last?.id == last.id else { return }
            comments[postId] = shown + page
            setMoreComments(postId, page.count == SocialPage.comments)
        } catch { show(error, or: "The comments could not be loaded.") }
    }

    private func setMoreComments(_ postId: String, _ more: Bool) {
        if more { moreComments.insert(postId) } else { moreComments.remove(postId) }
    }

    func createComment(postId: String, text: String, replyTo: SocialComment? = nil) async -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        do {
            // One level deep: a reply to a reply goes in the same thread and remembers whom it answers.
            try await call {
                try await self.service.createComment(postId: postId, text: clean, parentId: replyTo?.parentId ?? replyTo?.id, replyToId: replyTo?.id, session: $0)
            }
        } catch { show(error, or: "The comment could not be posted."); return false }
        store[postId]?.commentsCount += 1
        // On a long post the new comment is on the last page.
        if moreComments.contains(postId) { await loadMoreComments(postId: postId) } else { await reloadAllComments(postId: postId) }
        return true
    }

    /// Gets the same comments again without throwing away the pages that were already open.
    private func reloadAllComments(postId: String) async {
        guard let shown = comments[postId], shown.count >= SocialPage.comments else { return await loadComments(postId: postId) }
        setMoreComments(postId, true)
        await loadMoreComments(postId: postId)
    }

    func updateComment(_ comment: SocialComment, text: String) async -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard comment.userId == userId, !clean.isEmpty else { return false }
        do {
            try await call { try await self.service.updateComment(id: comment.id, text: clean, session: $0) }
            change(comment) { $0.text = clean; $0.editedAt = .now }
            return true
        } catch { show(error, or: "The comment could not be changed."); return false }
    }

    /// Your own comment, or one below your own post. Its replies go with it.
    func deleteComment(_ comment: SocialComment) async {
        do {
            try await call { try await self.service.deleteComment(id: comment.id, session: $0) }
            let before = comments[comment.postId]?.count ?? 0
            comments[comment.postId]?.removeAll { $0.id == comment.id || $0.parentId == comment.id }
            let removed = max(1, before - (comments[comment.postId]?.count ?? 0))
            if let count = store[comment.postId]?.commentsCount { store[comment.postId]?.commentsCount = max(0, count - removed) }
        } catch { show(error, or: "The comment could not be deleted.") }
    }

    func toggleCommentLike(_ comment: SocialComment) async {
        let liked = !comment.isLiked
        func set(_ value: Bool) { change(comment) { if $0.isLiked != value { $0.isLiked = value; $0.likeCount = max(0, $0.likeCount + (value ? 1 : -1)) } } }
        set(liked)
        do { try await call { try await self.service.setCommentLiked(liked, commentId: comment.id, session: $0) } }
        catch { set(!liked); show(error, or: "The like could not be saved.") }
    }

    private func change(_ comment: SocialComment, _ edit: (inout SocialComment) -> Void) {
        guard let index = comments[comment.postId]?.firstIndex(where: { $0.id == comment.id }), var value = comments[comment.postId]?[index] else { return }
        edit(&value)
        comments[comment.postId]?[index] = value
    }

    // MARK: People

    /// The ids of one page of people; nil when it could not be loaded.
    func loadPeople(_ source: SocialPeopleSource, query: String? = nil, offset: Int = 0) async -> [String]? {
        do {
            let found = try await call { session in
                switch source {
                case let .list(kind, userId): return try await self.service.people(kind, query: query, userId: userId, offset: offset, session: session)
                case let .likers(postId): return offset > 0 ? [] : try await self.service.postLikers(postId, session: session)
                }
            }
            // The list of likes tells only names; what is known about the person stays.
            for person in found where person.follow != nil || people[person.id] == nil { people[person.id] = person }
            return found.map(\.id)
        } catch { show(error, or: "The list could not be loaded."); return nil }
    }

    enum ProfileResult { case found(SocialProfile), missing, failed }

    func loadProfile(userId: String? = nil, handle: String? = nil) async -> ProfileResult {
        do {
            guard let profile = try await call({ try await self.service.profile(userId: userId, handle: handle, session: $0) }) else { return .missing }
            people[profile.person.id] = profile.person
            return .found(profile)
        } catch {
            show(error, or: "The profile could not be loaded.")
            return .failed
        }
    }

    func loadProfilePosts(_ userId: String) async {
        guard let page = try? await call({ try await self.service.profilePosts(userId, after: nil, session: $0) }) else { return }
        keep(page)
        profileFeeds[userId] = Page(ids: page.map(\.id), hasMore: page.count == SocialPage.posts, isLoaded: true)
    }

    func loadMoreProfilePosts(_ userId: String, after post: SocialPost) async {
        guard let shown = profileFeeds[userId], shown.hasMore, shown.ids.last == post.id, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let page = try? await call({ try await self.service.profilePosts(userId, after: post, session: $0) }), profileFeeds[userId] == shown else { return }
        keep(page)
        profileFeeds[userId]?.ids += page.map(\.id).filter { !shown.ids.contains($0) }
        profileFeeds[userId]?.hasMore = page.count == SocialPage.posts
    }

    /// Follows, or stops following or asking.
    func toggleFollow(_ person: SocialPerson) async {
        do {
            if person.follow == .accepted || person.follow == .requested {
                try await call { try await self.service.unfollow(person.id, session: $0) }
                people[person.id]?.follow = FollowStatus.none
            } else {
                let status = try await call { try await self.service.follow(person.id, session: $0) }
                people[person.id]?.follow = status
            }
            updateFriend(person.id)
        } catch { show(error, or: "Following could not be changed.") }
    }

    /// Answers a request. `accept: false` also takes away someone who already follows you.
    func respond(to person: SocialPerson, accept: Bool) async {
        do {
            try await call { try await self.service.respondToFollower(person.id, accept: accept, session: $0) }
            people[person.id]?.followsMe = accept ? .accepted : FollowStatus.none
            updateFriend(person.id)
            onStatusChange()
        } catch { show(error, or: "The follow request could not be answered.") }
    }

    private func updateFriend(_ id: String) {
        guard let person = people[id] else { return }
        people[id]?.isFriend = person.follow == .accepted && person.followsMe == .accepted
    }

    // MARK: Safety

    /// Works both ways: neither sees the other any more, and nobody follows anybody.
    func setBlocked(_ blocked: Bool, userId: String) async -> Bool {
        do { try await call { try await self.service.setBlocked(blocked, userId: userId, session: $0) } }
        catch { show(error, or: blocked ? "Blocking did not work. Try again." : "Unblocking did not work. Try again."); return false }
        people[userId]?.isBlocked = blocked
        if blocked {
            people[userId]?.follow = FollowStatus.none; people[userId]?.followsMe = FollowStatus.none; people[userId]?.isFriend = false
            hidePosts(of: userId)
            profileFeeds[userId] = nil
            for postId in comments.keys { comments[postId]?.removeAll { $0.userId == userId } }
            onStatusChange()
        }
        return true
    }

    /// Their posts and notifications stay away; they do not notice.
    func setMuted(_ muted: Bool, userId: String) async {
        do { try await call { try await self.service.setMuted(muted, userId: userId, session: $0) } }
        catch { return show(error, or: "Muting could not be changed.") }
        people[userId]?.isMuted = muted
        if muted { hidePosts(of: userId) }
    }

    func report(_ target: SocialReportTarget, reason: SocialReportReason, details: String) async -> Bool {
        do {
            try await call {
                try await self.service.report(kind: target.kind, id: target.id, reason: reason, details: details.trimmingCharacters(in: .whitespacesAndNewlines), session: $0)
            }
            return true
        } catch { show(error, or: "The report could not be sent. Try again."); return false }
    }

    func loadReports(open: Bool, offset: Int = 0) async -> [SocialReport]? {
        do { return try await call { try await self.service.reports(open: open, offset: offset, session: $0) } }
        catch { show(error, or: "The reports could not be loaded."); return nil }
    }

    func moderate(_ report: SocialReport, hide: Bool) async -> Bool {
        do {
            try await call { try await self.service.moderate(report, hide: hide, session: $0) }
            onStatusChange()
            return true
        } catch { show(error, or: "The report could not be handled."); return false }
    }

    private func hidePosts(of author: String) {
        feed.ids.removeAll { store[$0]?.authorId == author }
        saveCache()
    }

    // MARK: Helpers

    private func call<Result>(_ work: @escaping (ProgressaSession) async throws -> Result) async throws -> Result {
        guard let userId, let current = await session(false), current.userId == userId else { throw URLError(.userAuthenticationRequired) }
        do { return try await work(current) } catch let ProgressaClientError.server(code, message) where code == 401 {
            guard let renewed = await session(true), renewed.userId == userId else { throw ProgressaClientError.server(code, message) }
            return try await work(renewed)
        }
    }

    private func show(_ error: Error, or fallback: String) {
        if !Self.isCancelled(error) { message = Self.text(error, or: fallback) }
    }

    /// Our own rules explain themselves; anything technical becomes a plain sentence.
    private static func text(_ error: Error, or fallback: String) -> String { (error as? SocialRefusal)?.errorDescription ?? fallback }
    private static func isCancelled(_ error: Error) -> Bool { error is CancellationError || (error as? URLError)?.code == .cancelled }

    private func keep(_ posts: [SocialPost]) { for post in posts { store[post.id] = post } }

    private func forget(postId: String) {
        store[postId] = nil
        feed.ids.removeAll { $0 == postId }
        for user in profileFeeds.keys { profileFeeds[user]?.ids.removeAll { $0 == postId } }
        comments[postId] = nil
        saveCache()
    }

    /// Only the first page, for the next time the app opens.
    private func saveCache() {
        guard let userId, case .fresh = syncState else { return }
        try? cache.save(Array(posts.prefix(SocialPage.posts)), userId: userId, mode: mode)
    }

    private func loadCache() {
        guard let userId, let cached = cache.load(userId: userId, mode: mode) else { return }
        keep(cached.posts)
        feed = Page(ids: cached.posts.map(\.id))
    }
}
