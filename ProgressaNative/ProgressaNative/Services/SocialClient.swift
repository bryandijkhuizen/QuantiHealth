import Foundation

protocol SocialServing {
    /// The page after `last`, or the first one. Popular counts what is already shown instead.
    func feed(_ mode: FeedMode, after last: SocialPost?, offset: Int, session: ProgressaSession) async throws -> [SocialPost]
    func profilePosts(_ userId: String, after last: SocialPost?, session: ProgressaSession) async throws -> [SocialPost]
    /// Nil when the post is gone or not for this user.
    func post(_ id: String, session: ProgressaSession) async throws -> SocialPost?
    func createPost(text: String, visibility: String, photoPath: String?, workoutId: String?, session: ProgressaSession) async throws -> SocialPost
    func updatePost(id: String, text: String, session: ProgressaSession) async throws
    func deletePost(id: String, session: ProgressaSession) async throws
    func setPostLiked(_ liked: Bool, postId: String, session: ProgressaSession) async throws
    func postLikers(_ postId: String, session: ProgressaSession) async throws -> [SocialPerson]

    func comments(_ postId: String, after last: SocialComment?, session: ProgressaSession) async throws -> [SocialComment]
    func createComment(postId: String, text: String, parentId: String?, replyToId: String?, session: ProgressaSession) async throws
    func updateComment(id: String, text: String, session: ProgressaSession) async throws
    func deleteComment(id: String, session: ProgressaSession) async throws
    func setCommentLiked(_ liked: Bool, commentId: String, session: ProgressaSession) async throws

    func people(_ kind: SocialPeopleKind, query: String?, userId: String?, offset: Int, session: ProgressaSession) async throws -> [SocialPerson]
    /// By id, or by the handle of an invite link. Nil when there is no such person for this user.
    func profile(userId: String?, handle: String?, session: ProgressaSession) async throws -> SocialProfile?
    func follow(_ userId: String, session: ProgressaSession) async throws -> FollowStatus
    func unfollow(_ userId: String, session: ProgressaSession) async throws
    /// Also takes away someone who already follows.
    func respondToFollower(_ userId: String, accept: Bool, session: ProgressaSession) async throws

    func setBlocked(_ blocked: Bool, userId: String, session: ProgressaSession) async throws
    func setMuted(_ muted: Bool, userId: String, session: ProgressaSession) async throws
    func report(kind: String, id: String, reason: SocialReportReason, details: String, session: ProgressaSession) async throws
    func reports(open: Bool, offset: Int, session: ProgressaSession) async throws -> [SocialReport]
    func moderate(_ report: SocialReport, hide: Bool, session: ProgressaSession) async throws
}

/// The server said no, with a sentence for the user.
struct SocialRefusal: LocalizedError {
    let errorDescription: String?
}

enum SocialPage {
    static let posts = 20
    static let comments = 100
    static let people = 30
    static let reports = 50
}

final class SocialClient: SocialServing {
    private let baseURL: URL
    private let anonKey: String
    private let urlSession: URLSession

    init(
        bundle: Bundle = .main,
        baseURL: URL = URL(string: "https://supabase-progressa.bryandijkh.com")!,
        urlSession: URLSession = .shared,
        anonKey: String? = nil
    ) {
        self.anonKey = anonKey ?? bundle.object(forInfoDictionaryKey: "ProgressaSupabaseAnonKey") as? String ?? ""
        self.baseURL = baseURL
        self.urlSession = urlSession
    }

    // MARK: Posts

    func feed(_ mode: FeedMode, after last: SocialPost?, offset: Int, session: ProgressaSession) async throws -> [SocialPost] {
        var body: [String: Any] = ["p_mode": mode.rawValue.lowercased(), "p_lim": SocialPage.posts]
        if mode == .popular { body["p_offset"] = offset } else { addCursor(last?.cursor, last?.id, to: &body, before: true) }
        return try rows(from: await rpc("social_feed", body: body, session: session)).compactMap(post)
    }

    func profilePosts(_ userId: String, after last: SocialPost?, session: ProgressaSession) async throws -> [SocialPost] {
        var body: [String: Any] = ["p_user_id": userId, "p_lim": SocialPage.posts]
        addCursor(last?.cursor, last?.id, to: &body, before: true)
        return try rows(from: await rpc("social_profile_posts", body: body, session: session)).compactMap(post)
    }

    func post(_ id: String, session: ProgressaSession) async throws -> SocialPost? {
        (try await rpc("social_post", body: ["p_post_id": id], session: session) as? [String: Any]).flatMap(post)
    }

    func createPost(text: String, visibility: String, photoPath: String?, workoutId: String?, session: ProgressaSession) async throws -> SocialPost {
        var body: [String: Any] = ["p_text": text, "p_visibility": visibility]
        if let photoPath { body["p_photo_path"] = photoPath }
        if let workoutId { body["p_workout_id"] = workoutId }
        guard let row = try await rpc("social_create_post", body: body, session: session) as? [String: Any], let post = post(row) else {
            throw ProgressaClientError.invalidResponse
        }
        return post
    }

    func updatePost(id: String, text: String, session: ProgressaSession) async throws {
        var request = try restRequest(table: "posts", method: "PATCH", session: session, filters: [
            URLQueryItem(name: "id", value: "eq.\(id)"), URLQueryItem(name: "author_id", value: "eq.\(session.userId)"),
        ])
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text.isEmpty ? NSNull() : text as Any])
        try await perform(request)
    }

    func deletePost(id: String, session: ProgressaSession) async throws {
        try await perform(try restRequest(table: "posts", method: "DELETE", session: session, filters: [
            URLQueryItem(name: "id", value: "eq.\(id)"), URLQueryItem(name: "author_id", value: "eq.\(session.userId)"),
        ]))
    }

    func postLikers(_ postId: String, session: ProgressaSession) async throws -> [SocialPerson] {
        try rows(from: await rpc("list_post_likers", body: ["p_post_id": postId, "p_lim": 100], session: session)).compactMap(person)
    }

    func setPostLiked(_ liked: Bool, postId: String, session: ProgressaSession) async throws {
        if liked {
            var request = try restRequest(table: "post_likes", method: "POST", session: session)
            request.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["post_id": postId, "user_id": session.userId])
            try await perform(request)
        } else {
            try await perform(try restRequest(table: "post_likes", method: "DELETE", session: session, filters: [
                .init(name: "post_id", value: "eq.\(postId)"), .init(name: "user_id", value: "eq.\(session.userId)"),
            ]))
        }
    }

    // MARK: Comments

    func comments(_ postId: String, after last: SocialComment?, session: ProgressaSession) async throws -> [SocialComment] {
        var body: [String: Any] = ["p_post_id": postId, "p_lim": SocialPage.comments]
        addCursor(last?.cursor, last?.id, to: &body, before: false)
        return try rows(from: await rpc("social_comments", body: body, session: session)).compactMap { row in
            guard let id = string(row["id"]), let user = string(row["user_id"]), let text = string(row["text"]),
                  let created = date(row["created_at"]) else { return nil }
            return SocialComment(
                id: id, postId: postId, userId: user, parentId: string(row["parent_comment_id"]), replyToId: string(row["reply_to_comment_id"]),
                text: text, createdAt: created, cursor: string(row["created_at"]), editedAt: date(row["edited_at"]),
                authorName: string(row["author_name"]) ?? "User", authorHandle: string(row["author_handle"]),
                avatarPath: string(row["author_avatar_path"]), likeCount: integer(row["like_count"]),
                isLiked: boolean(row["viewer_has_liked"]), isHidden: boolean(row["hidden"])
            )
        }
    }

    func createComment(postId: String, text: String, parentId: String?, replyToId: String?, session: ProgressaSession) async throws {
        var request = try restRequest(table: "post_comments", method: "POST", session: session)
        var body: [String: Any] = ["post_id": postId, "user_id": session.userId, "text": text]
        if let parentId { body["parent_comment_id"] = parentId }
        if let replyToId { body["reply_to_comment_id"] = replyToId }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        try await perform(request)
    }

    func updateComment(id: String, text: String, session: ProgressaSession) async throws {
        var request = try restRequest(table: "post_comments", method: "PATCH", session: session, filters: [
            .init(name: "id", value: "eq.\(id)"), .init(name: "user_id", value: "eq.\(session.userId)"),
        ])
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "text": text, "edited_at": ISO8601DateFormatter().string(from: .now),
        ])
        try await perform(request)
    }

    func deleteComment(id: String, session: ProgressaSession) async throws {
        try await perform(try restRequest(table: "post_comments", method: "DELETE", session: session, filters: [
            .init(name: "id", value: "eq.\(id)"),
        ]))
    }

    func setCommentLiked(_ liked: Bool, commentId: String, session: ProgressaSession) async throws {
        if liked {
            var request = try restRequest(table: "post_comment_likes", method: "POST", session: session)
            request.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["comment_id": commentId, "user_id": session.userId])
            try await perform(request)
        } else {
            try await perform(try restRequest(table: "post_comment_likes", method: "DELETE", session: session, filters: [
                .init(name: "comment_id", value: "eq.\(commentId)"), .init(name: "user_id", value: "eq.\(session.userId)"),
            ]))
        }
    }

    // MARK: People

    func people(_ kind: SocialPeopleKind, query: String?, userId: String?, offset: Int, session: ProgressaSession) async throws -> [SocialPerson] {
        var body: [String: Any] = ["p_kind": kind.rawValue, "p_offset": offset, "p_lim": SocialPage.people]
        if let query { body["p_query"] = query }
        if let userId { body["p_user_id"] = userId }
        return try rows(from: await rpc("social_people", body: body, session: session)).compactMap(person)
    }

    func profile(userId: String?, handle: String?, session: ProgressaSession) async throws -> SocialProfile? {
        let body: [String: Any] = userId.map { ["p_user_id": $0] } ?? ["p_handle": handle ?? ""]
        guard let row = try await rpc("social_profile", body: body, session: session) as? [String: Any], let person = person(row) else { return nil }
        return SocialProfile(
            person: person, canView: boolean(row["can_view"]),
            followers: integer(row["followers_count"]), following: integer(row["following_count"])
        )
    }

    func follow(_ userId: String, session: ProgressaSession) async throws -> FollowStatus {
        let value = try await rpc("request_follow", body: ["p_target": userId], session: session)
        let object = (value as? [[String: Any]])?.first ?? value as? [String: Any]
        guard let status = string(object?["status"]).flatMap({ FollowStatus(rawValue: $0.lowercased()) }) else { throw ProgressaClientError.invalidResponse }
        return status
    }

    func unfollow(_ userId: String, session: ProgressaSession) async throws {
        try await rpc("unfollow", body: ["p_target": userId], session: session)
    }

    func respondToFollower(_ userId: String, accept: Bool, session: ProgressaSession) async throws {
        try await rpc("respond_follow_request", body: ["p_follower": userId, "p_action": accept ? "accept" : "reject"], session: session)
    }

    // MARK: Safety

    func setBlocked(_ blocked: Bool, userId: String, session: ProgressaSession) async throws {
        try await rpc("social_block", body: ["p_user_id": userId, "p_blocked": blocked], session: session)
    }

    func setMuted(_ muted: Bool, userId: String, session: ProgressaSession) async throws {
        try await rpc("social_mute", body: ["p_user_id": userId, "p_muted": muted], session: session)
    }

    func report(kind: String, id: String, reason: SocialReportReason, details: String, session: ProgressaSession) async throws {
        try await rpc("social_report", body: [
            "p_target_type": kind, "p_target_id": id, "p_reason": reason.rawValue, "p_details": details,
        ], session: session)
    }

    func reports(open: Bool, offset: Int, session: ProgressaSession) async throws -> [SocialReport] {
        let body: [String: Any] = ["p_open": open, "p_offset": offset, "p_lim": SocialPage.reports]
        return try rows(from: await rpc("social_reports", body: body, session: session)).compactMap { row in
            guard let kind = string(row["target_type"]), let id = string(row["target_id"]), let user = string(row["user_id"]) else { return nil }
            return SocialReport(
                kind: kind, targetId: id, status: string(row["status"]) ?? "open", latestAt: date(row["latest_at"]) ?? .distantPast,
                count: integer(row["reports"]), reasons: row["reasons"] as? [String] ?? [], details: row["details"] as? [String] ?? [],
                reportedText: string(row["reported_text"]), currentText: string(row["current_text"]), isGone: boolean(row["gone"]),
                photoPath: string(row["photo_path"]), userId: user, userName: string(row["user_name"]) ?? "User",
                userHandle: string(row["user_handle"]), userAvatarPath: string(row["user_avatar_path"])
            )
        }
    }

    func moderate(_ report: SocialReport, hide: Bool, session: ProgressaSession) async throws {
        try await rpc("social_moderate", body: [
            "p_target_type": report.kind, "p_target_id": report.targetId, "p_action": hide ? "hide" : "dismiss",
        ], session: session)
    }

    // MARK: Requests

    /// Pages go by the exact time of the last row; a rounded one would skip or repeat a post.
    private func addCursor(_ time: String?, _ id: String?, to body: inout [String: Any], before: Bool) {
        guard let time, let id else { return }
        body[before ? "p_before" : "p_after"] = time
        body[before ? "p_before_id" : "p_after_id"] = id
    }

    @discardableResult
    private func rpc(_ name: String, body: [String: Any], session: ProgressaSession) async throws -> Any {
        var request = try restRequest(table: "rpc/\(name)", method: "POST", session: session)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await urlSession.data(for: request)
        try validate(response, data: data)
        // Functions without a result answer with nothing, and a missing post is a bare null.
        return data.isEmpty ? NSNull() : try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }

    private func restRequest(table: String, method: String, session: ProgressaSession, filters: [URLQueryItem] = []) throws -> URLRequest {
        guard !anonKey.isEmpty else { throw ProgressaClientError.configuration }
        var components = URLComponents(url: baseURL.appendingPathComponent("rest/v1/\(table)"), resolvingAgainstBaseURL: false)!
        components.queryItems = filters
        guard let url = components.url else { throw ProgressaClientError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        return request
    }

    private func perform(_ request: URLRequest) async throws {
        let (data, response) = try await urlSession.data(for: request)
        try validate(response, data: data)
    }

    private func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw ProgressaClientError.invalidResponse }
        guard 200..<300 ~= http.statusCode else {
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            switch string(object?["code"]) {
            case "P0001": throw SocialRefusal(errorDescription: string(object?["message"])) // raised by our own rules, written for people
            case "42501": throw SocialRefusal(errorDescription: "You cannot do this right now.")
            default: break
            }
            throw ProgressaClientError.server(http.statusCode, string(object?["message"] ?? object?["error"]) ?? "Request failed")
        }
    }

    private func rows(from value: Any) throws -> [[String: Any]] {
        guard let rows = value as? [[String: Any]] else { throw ProgressaClientError.invalidResponse }
        return rows
    }

    private func post(_ row: [String: Any]) -> SocialPost? {
        guard let id = string(row["id"]), let author = string(row["author_id"]), let created = date(row["created_at"]) else { return nil }
        let title = string(row["workout_title"])
        return SocialPost(
            id: id, authorId: author, text: string(row["text"]), visibility: string(row["visibility"]) ?? "public",
            createdAt: created, cursor: string(row["created_at"]), authorName: string(row["author_name"]) ?? "User",
            authorHandle: string(row["author_handle"]), avatarPath: string(row["author_avatar_path"]),
            type: string(row["type"]) ?? "post", photoPath: string(row["photo_path"]), workoutTitle: title,
            workoutShare: workoutSnapshot(row["workout_snapshot"], workoutId: string(row["workout_id"]) ?? "", title: title ?? "Workout"),
            likeCount: integer(row["like_count"]), commentsCount: integer(row["comments_count"]),
            liked: boolean(row["viewer_has_liked"]), hidden: boolean(row["hidden"])
        )
    }

    private func person(_ row: [String: Any]) -> SocialPerson? {
        guard let id = string(row["user_id"]) else { return nil }
        return SocialPerson(
            userId: id, fullName: string(row["full_name"]) ?? "User", handle: string(row["handle"]), avatarPath: string(row["avatar_path"]),
            isPrivate: string(row["profile_visibility"]) == "private",
            follow: string(row["follow_status"]).flatMap(FollowStatus.init), followsMe: string(row["follows_me"]).flatMap(FollowStatus.init),
            isFriend: boolean(row["is_friend"]), isMuted: boolean(row["muted"]), isBlocked: boolean(row["blocked"])
        )
    }

    private func workoutSnapshot(_ value: Any?, workoutId: String, title: String) -> WorkoutShareSnapshot? {
        guard let decoded = deepJSON(value) else { return nil }
        let object = decoded as? [String: Any]
        let rawGroups = decoded as? [Any] ?? object?["groups"] as? [Any] ?? object?["Groups"] as? [Any] ?? []
        let groups = rawGroups.compactMap { raw -> WorkoutShareGroup? in
            guard let group = raw as? [String: Any] else { return nil }
            let name = string(group["exercise_name"] ?? group["exerciseName"]) ?? "Exercise"
            let id = string(group["exercise_block_id"] ?? group["exerciseBlockId"]) ?? "\(name)-\(UUID().uuidString)"
            let sets = (group["sets"] as? [[String: Any]] ?? []).map {
                WorkoutShareSet(weightKg: number($0["weight_kg"] ?? $0["weightKg"]), reps: integerOptional($0["reps"]))
            }
            return WorkoutShareGroup(id: id, exerciseName: name, sets: sets)
        }
        return WorkoutShareSnapshot(
            workoutId: string(object?["workout_id"] ?? object?["workoutId"]) ?? workoutId,
            workoutTitle: string(object?["workout_title"] ?? object?["workoutTitle"]) ?? title,
            workoutCreatedAt: date(object?["workout_created_at"] ?? object?["workoutCreatedAt"]), groups: groups,
            activityType: string(object?["activity_type"] ?? object?["activityType"]),
            durationSeconds: number(object?["duration_secs"] ?? object?["durationSeconds"]),
            calories: number(object?["calories"]),
            averageHeartRate: number(object?["avg_heart_rate"] ?? object?["avgHeartRate"]),
            maxHeartRate: number(object?["max_heart_rate"] ?? object?["maxHeartRate"]),
            location: string(object?["location"]), distanceMeters: number(object?["distance_m"] ?? object?["distanceM"])
        )
    }

    private func deepJSON(_ value: Any?) -> Any? {
        guard let value, !(value is NSNull) else { return nil }
        guard let text = value as? String else { return value }
        guard let data = text.data(using: .utf8), let decoded = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return decoded is String ? deepJSON(decoded) : decoded
    }

    private func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        return string(value).flatMap(Double.init)
    }

    private func integerOptional(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return string(value).flatMap(Int.init)
    }

    private func boolean(_ value: Any?) -> Bool { (value as? NSNumber)?.boolValue ?? false }

    private func string(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        let text = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func integer(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? Int(string(value) ?? "") ?? 0 }

    private func date(_ value: Any?) -> Date? {
        guard let value = string(value) else { return nil }
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
