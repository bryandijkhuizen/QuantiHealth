import Foundation

enum FeedMode: String, CaseIterable, Codable, Identifiable {
    case following = "Following"
    case recent = "Recent"
    case popular = "Popular"
    var id: String { rawValue }
}

struct SocialPost: Identifiable, Hashable, Codable {
    let id: String
    let authorId: String
    var text: String?
    var visibility: String
    var createdAt: Date
    /// The time exactly as the server wrote it, to ask for the page after this post.
    var cursor: String? = nil
    var authorName: String
    var authorHandle: String? = nil
    var avatarPath: String? = nil
    var type: String
    var photoPath: String? = nil
    var workoutTitle: String? = nil
    var workoutShare: WorkoutShareSnapshot? = nil
    var likeCount: Int
    var commentsCount: Int
    /// Nil in copies saved by an older version.
    var liked: Bool? = nil
    /// Taken away by an admin; only the author still sees it.
    var hidden: Bool? = nil

    var isLiked: Bool { liked == true }
    var isHidden: Bool { hidden == true }
    var hasAttachment: Bool { photoPath != nil || workoutShare != nil || workoutTitle != nil }
}

struct WorkoutShareSnapshot: Hashable, Codable {
    var workoutId: String
    var workoutTitle: String
    var workoutCreatedAt: Date?
    var groups: [WorkoutShareGroup]
    var activityType: String?
    var durationSeconds: Double?
    var calories: Double?
    var averageHeartRate: Double?
    var maxHeartRate: Double?
    var location: String?
    var distanceMeters: Double?

    var totalSets: Int { groups.reduce(0) { $0 + $1.sets.count } }
    var isCardio: Bool {
        guard groups.isEmpty, let key = activityType?.lowercased(), !key.isEmpty else { return false }
        return !key.contains("strength") && !key.contains("weight training")
    }
}

struct WorkoutShareGroup: Hashable, Codable, Identifiable {
    var id: String
    var exerciseName: String
    var sets: [WorkoutShareSet]
}

struct WorkoutShareSet: Hashable, Codable {
    var weightKg: Double?
    var reps: Int?
}

enum SocialVisibility: String, CaseIterable, Identifiable {
    case everyone = "public", friends, onlyMe = "private"
    var id: String { rawValue }
}

/// What someone fills in for a new post.
struct SocialPostDraft: Equatable {
    var text = ""
    var visibility = SocialVisibility.everyone
    var photo: Data? = nil
    var workoutId: String? = nil

    static let maxLength = 2000
    var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canPost: Bool { cleanText.unicodeScalars.count <= Self.maxLength && (!cleanText.isEmpty || photo != nil || workoutId != nil) }
}

enum FollowStatus: String { case none, requested, accepted }

struct SocialPerson: Identifiable, Hashable {
    let userId: String
    var fullName: String
    var handle: String? = nil
    var avatarPath: String? = nil
    var isPrivate = false
    /// Nil when the list this came from does not tell.
    var follow: FollowStatus? = nil
    var followsMe: FollowStatus? = nil
    var isFriend = false
    var isMuted = false
    var isBlocked = false
    var id: String { userId }
}

struct SocialProfile: Hashable {
    let person: SocialPerson
    var canView: Bool
    var followers: Int
    var following: Int
}

enum SocialPeopleKind: String {
    case search, suggestions, friends, followers, following, incoming, outgoing, blocked, muted
}

enum SocialPeopleSource: Hashable {
    case list(SocialPeopleKind, of: String? = nil)
    case likers(postId: String)
}

struct SocialComment: Identifiable, Hashable {
    let id: String
    let postId: String
    let userId: String
    var parentId: String?
    var replyToId: String? = nil
    var text: String
    let createdAt: Date
    var cursor: String? = nil
    var editedAt: Date?
    var authorName: String
    var authorHandle: String?
    var avatarPath: String?
    var likeCount: Int
    var isLiked: Bool
    var isHidden = false
}

extension [SocialComment] {
    /// Every comment followed by its replies, oldest first. A reply to a reply stays in the same thread.
    var threaded: [SocialComment] {
        let parents = Dictionary(uniqueKeysWithValues: map { ($0.id, $0.parentId) })
        func root(_ id: String) -> String {
            var current = id, steps = 0
            while let parent = parents[current] ?? nil, parents[parent] != nil, steps < count { current = parent; steps += 1 }
            return current
        }
        let replies = Dictionary(grouping: filter { root($0.id) != $0.id }) { root($0.id) }
        return filter { root($0.id) == $0.id }.flatMap { [$0] + (replies[$0.id] ?? []) }
    }
}

enum SocialReportReason: String, CaseIterable, Identifiable {
    case spam, harassment, hate, sexual, violence, selfHarm = "self_harm", other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .spam: return "Spam or misleading"
        case .harassment: return "Bullying or harassment"
        case .hate: return "Hate speech"
        case .sexual: return "Nudity or sexual content"
        case .violence: return "Violence or threats"
        case .selfHarm: return "Self-harm"
        case .other: return "Something else"
        }
    }
}

enum SocialReportTarget: Hashable, Identifiable {
    case post(SocialPost), comment(SocialComment), user(SocialPerson)

    var kind: String {
        switch self { case .post: return "post"; case .comment: return "comment"; case .user: return "user" }
    }
    var id: String {
        switch self { case let .post(value): return value.id; case let .comment(value): return value.id; case let .user(value): return value.id }
    }
    var author: (id: String, name: String) {
        switch self {
        case let .post(value): return (value.authorId, value.authorName)
        case let .comment(value): return (value.userId, value.authorName)
        case let .user(value): return (value.id, value.fullName)
        }
    }
}

/// One reported post, comment or person, with everything reported about it. Only for admins.
struct SocialReport: Identifiable, Hashable {
    let kind: String
    let targetId: String
    var status: String
    var latestAt: Date
    var count: Int
    var reasons: [String]
    var details: [String]
    var reportedText: String?
    var currentText: String?
    var isGone: Bool
    var photoPath: String?
    var userId: String
    var userName: String
    var userHandle: String?
    var userAvatarPath: String?
    var id: String { "\(kind)-\(targetId)" }
}

/// The numbers on the badges, and whether this is an admin.
struct SocialStatus: Equatable {
    var unread = 0
    var requests = 0
    var isModerator = false
    var openReports = 0
}

/// Every place in the social part that can be opened from a row, a link or a notification.
enum SocialRoute: Hashable {
    case post(String, commentId: String? = nil)
    case person(String)
    case handle(String)
    case people(SocialPeopleSource)
    case friends
    case notifications
    case notificationSettings
    case reports

    /// progressa://profile/<handle>, from an invite link.
    init?(url: URL) {
        guard url.scheme == "progressa", let value = url.pathComponents.dropFirst().first else { return nil }
        switch url.host {
        case "profile" where value.range(of: "^[A-Za-z0-9][A-Za-z0-9_]{2,19}$", options: .regularExpression) != nil: self = .handle(value.lowercased())
        case "post" where UUID(uuidString: value) != nil: self = .post(value.lowercased())
        default: return nil
        }
    }

    /// Where a notification leads. Nil when there is nothing to open.
    init?(notificationType type: String, postId: String?, commentId: String?, actorId: String?) {
        if type == "moderation_report" { self = .reports }
        else if let postId { self = .post(postId, commentId: commentId) }
        else if let actorId { self = .person(actorId) }
        else { return nil }
    }

    /// What the server puts in a push message.
    init?(push: [AnyHashable: Any]) {
        guard let type = push["type"] as? String, push["notification_id"] is String else { return nil }
        self = Self(notificationType: type, postId: push["post_id"] as? String, commentId: push["comment_id"] as? String,
                    actorId: push["actor_id"] as? String) ?? .notifications
    }
}

enum SocialText {
    static func inviteURL(handle: String) -> URL? { URL(string: "https://api.quantivita.bryandijkh.com/invite/\(handle)") }

    /// The text with every @handle as a link to that profile; the same rule as the server's for who is told.
    static func linked(_ text: String) -> AttributedString {
        var result = AttributedString()
        let pattern = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9_@.])@([A-Za-z0-9][A-Za-z0-9_]{2,19})(?![A-Za-z0-9_])")
        var end = text.startIndex
        for match in pattern?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
            guard let whole = Range(match.range, in: text), let handle = Range(match.range(at: 1), in: text) else { continue }
            result += AttributedString(String(text[end..<whole.lowerBound]))
            var mention = AttributedString(String(text[whole]))
            mention.link = URL(string: "progressa://profile/\(text[handle])")
            result += mention
            end = whole.upperBound
        }
        return result + AttributedString(String(text[end...]))
    }
}

struct CachedFeed: Codable, Equatable {
    let posts: [SocialPost]
    let savedAt: Date
}

enum FeedSyncState: Equatable {
    case idle
    case fresh(Date)
    case cached(Date?)
}
