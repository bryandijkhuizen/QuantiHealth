import Foundation

struct ProgressaNotification: Identifiable, Hashable {
    let id: String
    let actorId: String?
    let type: String
    let postId: String?
    let commentId: String?
    let message: String
    /// The first words of the comment or post it is about.
    var preview: String? = nil
    let createdAt: Date
    /// The time exactly as the server wrote it, to ask for the page after this one.
    var cursor: String? = nil
    var readAt: Date?
    /// Nil for a message from Progressa itself.
    var actorName: String?
    var actorHandle: String?
    var actorAvatarPath: String?
    /// A decision of ours that the reader may ask us to look at again, once.
    var canAppeal = false
    var appealedAt: Date?
    var isUnread: Bool { readAt == nil }
    var isFollowRequest: Bool { type == "follow_request" }
    var route: SocialRoute? { SocialRoute(notificationType: type, postId: postId, commentId: commentId, actorId: actorId) }
}

struct ProgressaNotificationPreferences: Equatable {
    var newFollowers = true
    var followRequests = true
    var likes = true
    var comments = true
    var replies = true
    var mentions = true
}
