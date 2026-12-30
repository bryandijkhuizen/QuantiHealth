import Foundation

protocol ProgressaNotificationServing {
    /// The page after `last`, or the first one.
    func list(after last: ProgressaNotification?, session: ProgressaSession) async throws -> [ProgressaNotification]
    /// Nil marks everything. Returns what is left unread.
    func markRead(ids: [String]?, session: ProgressaSession) async throws -> Int
    func status(session: ProgressaSession) async throws -> SocialStatus
    func respond(notification: ProgressaNotification, accept: Bool, session: ProgressaSession) async throws
    /// Asks us to look again at a decision, with the reason why.
    func appeal(notification: ProgressaNotification, text: String, session: ProgressaSession) async throws
    func preferences(session: ProgressaSession) async throws -> ProgressaNotificationPreferences
    func save(_ value: ProgressaNotificationPreferences, session: ProgressaSession) async throws
    func registerDevice(token: String, environment: String, session: ProgressaSession) async throws
    func unregisterDevice(token: String, session: ProgressaSession) async throws
}

final class ProgressaNotificationService: ProgressaNotificationServing {
    static let pageSize = 40
    private let baseURL: URL
    private let anonKey: String
    private let urlSession: URLSession

    init(bundle: Bundle = .main, baseURL: URL? = nil, anonKey: String? = nil, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
            ?? (bundle.object(forInfoDictionaryKey: "ProgressaSupabaseURL") as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://supabase-progressa.bryandijkh.com")!
        self.anonKey = anonKey ?? (bundle.object(forInfoDictionaryKey: "ProgressaSupabaseAnonKey") as? String ?? "")
        self.urlSession = urlSession
    }

    func list(after last: ProgressaNotification?, session: ProgressaSession) async throws -> [ProgressaNotification] {
        var body: [String: Any] = ["p_lim": Self.pageSize]
        if let last, let cursor = last.cursor { body["p_before"] = cursor; body["p_before_id"] = last.id }
        guard let rows = try await request("rpc/social_notifications", method: "POST", body: body, session: session) as? [[String: Any]] else {
            throw ProgressaClientError.invalidResponse
        }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let type = row["type"] as? String, let created = Self.date(row["created_at"]) else { return nil }
            let payload = row["payload"] as? [String: Any]
            return ProgressaNotification(
                id: id, actorId: row["actor_id"] as? String, type: type, postId: row["post_id"] as? String,
                commentId: row["comment_id"] as? String, message: Self.message(type: type, payload: payload),
                preview: (payload?["text_preview"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                createdAt: created, cursor: row["created_at"] as? String, readAt: Self.date(row["read_at"]),
                actorName: row["actor_name"] as? String, actorHandle: row["actor_handle"] as? String,
                actorAvatarPath: row["actor_avatar_path"] as? String,
                canAppeal: type == "moderation_hidden" && payload?["can_appeal"] as? Bool == true,
                appealedAt: type == "moderation_hidden" ? Self.date(row["handled_at"]) : nil
            )
        }
    }

    func markRead(ids: [String]?, session: ProgressaSession) async throws -> Int {
        let left = try await request("rpc/social_mark_read", method: "POST", body: ["p_ids": ids.map { $0 as Any } ?? NSNull()], session: session)
        return (left as? NSNumber)?.intValue ?? 0
    }

    func status(session: ProgressaSession) async throws -> SocialStatus {
        guard let row = try await request("rpc/social_status", method: "POST", body: [String: Any](), session: session) as? [String: Any] else {
            throw ProgressaClientError.invalidResponse
        }
        func count(_ key: String) -> Int { (row[key] as? NSNumber)?.intValue ?? 0 }
        return SocialStatus(unread: count("unread"), requests: count("requests"), isModerator: row["moderator"] as? Bool ?? false, openReports: count("open_reports"))
    }

    /// The server also marks the notification as handled.
    func respond(notification: ProgressaNotification, accept: Bool, session: ProgressaSession) async throws {
        guard let actor = notification.actorId else { throw ProgressaClientError.invalidResponse }
        try await request("rpc/respond_follow_request", method: "POST", body: ["p_follower": actor, "p_action": accept ? "accept" : "reject"], session: session)
    }

    func appeal(notification: ProgressaNotification, text: String, session: ProgressaSession) async throws {
        try await request("rpc/social_appeal", method: "POST", body: ["p_notification_id": notification.id, "p_text": text], session: session)
    }

    func preferences(session: ProgressaSession) async throws -> ProgressaNotificationPreferences {
        let rows = try await request("notification_prefs", query: [
            .init(name: "select", value: "push_new_followers,push_follow_requests,push_likes,push_comments,push_replies,push_mentions"),
            .init(name: "user_id", value: "eq.\(session.userId)"), .init(name: "limit", value: "1"),
        ], session: session) as? [[String: Any]]
        guard let row = rows?.first else { return .init() }
        func isOn(_ key: String) -> Bool { row[key] as? Bool ?? true }
        return .init(
            newFollowers: isOn("push_new_followers"), followRequests: isOn("push_follow_requests"), likes: isOn("push_likes"),
            comments: isOn("push_comments"), replies: isOn("push_replies"), mentions: isOn("push_mentions")
        )
    }

    func save(_ value: ProgressaNotificationPreferences, session: ProgressaSession) async throws {
        try await request("notification_prefs", method: "POST", query: [.init(name: "on_conflict", value: "user_id")], body: [[
            "user_id": session.userId, "push_new_followers": value.newFollowers, "push_follow_requests": value.followRequests,
            "push_likes": value.likes, "push_comments": value.comments, "push_replies": value.replies, "push_mentions": value.mentions,
        ]], prefer: "resolution=merge-duplicates,return=minimal", session: session)
    }

    func registerDevice(token: String, environment: String, session: ProgressaSession) async throws {
        try await request("rpc/social_register_push", method: "POST", body: ["p_token": token, "p_environment": environment], session: session)
    }

    func unregisterDevice(token: String, session: ProgressaSession) async throws {
        try await request("rpc/social_unregister_push", method: "POST", body: ["p_token": token], session: session)
    }

    @discardableResult
    private func request(
        _ table: String, method: String = "GET", query: [URLQueryItem] = [], body: Any? = nil,
        prefer: String = "return=representation", session: ProgressaSession
    ) async throws -> Any {
        guard !anonKey.isEmpty else { throw ProgressaClientError.configuration }
        var components = URLComponents(url: baseURL.appendingPathComponent("rest/v1/\(table)"), resolvingAgainstBaseURL: false)!
        components.queryItems = query
        var request = URLRequest(url: components.url!); request.httpMethod = method
        request.setValue(anonKey, forHTTPHeaderField: "apikey"); request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "content-type"); request.setValue(prefer, forHTTPHeaderField: "Prefer")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProgressaClientError.invalidResponse }
        guard 200..<300 ~= http.statusCode else { throw ProgressaClientError.server(http.statusCode, "") }
        return data.isEmpty ? NSNull() : try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }

    private static func date(_ value: Any?) -> Date? {
        guard let value = value as? String else { return nil }
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private static func message(type: String, payload: [String: Any]?) -> String {
        switch type {
        case "follow_request": return "wants to follow you"
        case "follow_accepted": return "started following you"
        case "follow_approved": return "accepted your follow request"
        case "post_like": return "liked your post"
        case "comment_like": return "liked your comment"
        case "post_comment": return "commented on your post"
        case "comment_reply": return "replied to your comment"
        case "mention": return payload?["message"] as? String ?? "mentioned you"
        default: return payload?["message"] as? String ?? "New notification"
        }
    }
}
