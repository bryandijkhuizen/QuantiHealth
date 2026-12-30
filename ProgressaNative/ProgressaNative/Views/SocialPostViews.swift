import PhotosUI
import SwiftUI
import UIKit

// MARK: One post

/// The post on top, the conversation below it and a field to join in.
struct SocialPostScreen: View {
    let postId: String
    /// The comment a notification is about.
    var commentId: String? = nil
    @EnvironmentObject private var model: SocialModel
    @EnvironmentObject private var app: ProgressaModel
    @Environment(\.pgAccent) private var accent
    @Environment(\.pgTabBarInset) private var tabBarInset
    @Environment(\.openSocial) private var openSocial
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var replyTarget: SocialComment?
    @State private var editing: SocialComment?
    @State private var reporting: SocialReportTarget?
    @State private var isLoaded = false
    @State private var sending = false
    @FocusState private var isWriting: Bool

    var body: some View {
        ScrollViewReader { proxy in
            PGList {
                if let post = model.post(postId) {
                    Section {
                        SocialPostContent(post: post)
                        HStack(spacing: PGSpacing.sm) {
                            SocialLikeButton(post: post)
                            if post.likeCount > 0 {
                                Button("Who liked this") { openSocial(.people(.likers(postId: post.id))) }.buttonStyle(.pgSecondary)
                            }
                        }
                    }
                    .listRowSeparator(.hidden)
                    comments(post)
                }
            }
            .environment(\.pgTabBarInset, model.post(postId) == nil ? tabBarInset : 0)
            .refreshable { await load() }
            .task {
                await load()
                await show(commentId, proxy)
            }
        }
        .overlay {
            if model.post(postId) == nil {
                if isLoaded {
                    SocialEmptyState(systemImage: "eye.slash", title: "Post not available", message: "It was deleted, or it is not shared with you.")
                } else { ProgressView() }
            }
        }
        .safeAreaInset(edge: .bottom) { if model.post(postId) != nil { composer } }
        .navigationTitle("Post")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { SocialCommentEditor(comment: $0) }
        .sheet(item: $reporting) { SocialReportSheet(target: $0) }
        // Deleted from here, or its author was just blocked.
        .onChange(of: model.post(postId) == nil) { gone in if gone, isLoaded { dismiss() } }
    }

    private func load() async {
        if await model.loadPost(postId) { await model.loadComments(postId: postId) }
        isLoaded = true
    }

    private func show(_ commentId: String?, _ proxy: ScrollViewProxy) async {
        guard let commentId else { return }
        for _ in 0..<5 where model.comments[postId]?.contains(where: { $0.id == commentId }) == false && model.moreComments.contains(postId) {
            await model.loadMoreComments(postId: postId)
        }
        try? await Task.sleep(for: .milliseconds(200)) // the list lays out the new rows first
        withAnimation { proxy.scrollTo(commentId, anchor: .center) }
    }

    @ViewBuilder private func comments(_ post: SocialPost) -> some View {
        let comments = (model.comments[postId] ?? []).threaded
        Section {
            if comments.isEmpty {
                Text(model.comments[postId] == nil && !isLoaded ? "Loading comments…" : "No comments yet. Start the conversation.")
                    .foregroundStyle(PGColor.muted).font(PGFont.caption())
            }
            ForEach(comments) { comment in
                SocialCommentRow(comment: comment, post: post) {
                    replyTarget = comment
                    isWriting = true
                } onEdit: { editing = comment } onReport: { reporting = .comment(comment) }
                .listRowBackground(comment.id == commentId ? accent.tint : PGColor.surface)
                .id(comment.id)
            }
            if model.moreComments.contains(postId) {
                Button("Show more comments") { Task { await model.loadMoreComments(postId: postId) } }
                    .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
            }
        } header: {
            HStack { Text("Comments").pgHeader(); Spacer(); Text("\(post.commentsCount)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let replyTarget {
                HStack {
                    Text("Replying to \(replyTarget.authorHandle.map { "@\($0)" } ?? replyTarget.authorName)")
                        .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    Spacer()
                    Button { self.replyTarget = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(PGColor.muted).frame(width: 44, height: 28) }
                        .accessibilityLabel("Cancel reply")
                }
            }
            HStack(alignment: .bottom) {
                TextField(replyTarget == nil ? "Write a comment" : "Write a reply", text: $draft, axis: .vertical)
                    .lineLimit(1...5).focused($isWriting)
                    .padding(.horizontal, PGSpacing.md).padding(.vertical, 11)
                    .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
                Button("Send") { Task { await send() } }
                    .buttonStyle(PGSecondaryButtonStyle(tint: accent.text))
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, PGSpacing.lg).padding(.top, PGSpacing.sm).padding(.bottom, PGSpacing.sm + tabBarInset)
        .background(PGColor.background)
    }

    private func send() async {
        sending = true
        defer { sending = false }
        if await model.createComment(postId: postId, text: draft, replyTo: replyTarget) { draft = ""; replyTarget = nil; isWriting = false }
    }
}

private struct SocialCommentRow: View {
    let comment: SocialComment
    let post: SocialPost
    let onReply: () -> Void
    let onEdit: () -> Void
    let onReport: () -> Void
    @EnvironmentObject private var model: SocialModel
    @EnvironmentObject private var app: ProgressaModel
    @Environment(\.pgAccent) private var accent
    @Environment(\.openSocial) private var openSocial
    @State private var deleting = false

    private var isMine: Bool { comment.userId == model.userId }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button { openSocial(.person(comment.userId)) } label: {
                ProgressaAvatarView(path: comment.avatarPath, fallback: comment.authorName, session: app.session, size: 34)
            }
            .buttonStyle(.plain).accessibilityLabel("Profile of \(comment.authorName)")
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(comment.authorName).font(PGFont.captionBold()).foregroundStyle(PGColor.ink)
                    if let handle = comment.authorHandle { Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                }
                .lineLimit(1)
                Text(SocialText.linked(comment.text)).font(PGFont.body()).foregroundStyle(PGColor.ink)
                if comment.isHidden { Text("Hidden by an admin").font(PGFont.micro()).foregroundStyle(PGColor.warning) }
                Text(comment.createdAt.formatted(date: .abbreviated, time: .shortened) + (comment.editedAt == nil ? "" : ", edited"))
                    .font(PGFont.micro()).foregroundStyle(PGColor.muted)
                HStack(spacing: PGSpacing.lg) {
                    Button { Task { await model.toggleCommentLike(comment) } } label: {
                        Label("\(comment.likeCount)", systemImage: comment.isLiked ? "heart.fill" : "heart").frame(minHeight: 32)
                    }
                    .tint(comment.isLiked ? accent.text : PGColor.muted)
                    .accessibilityLabel("\(comment.likeCount) likes").accessibilityAddTraits(comment.isLiked ? .isSelected : [])
                    Button(action: onReply) { Label("Reply", systemImage: "arrowshape.turn.up.left").frame(minHeight: 32) }.tint(PGColor.muted)
                }
                .font(PGFont.micro()).buttonStyle(.borderless)
            }
            Spacer(minLength: 0)
            Menu {
                if isMine { Button("Edit", systemImage: "pencil", action: onEdit) }
                else { Button("Report comment", systemImage: "flag", action: onReport) }
                if isMine || model.isMine(post) { Button("Delete", systemImage: "trash", role: .destructive) { deleting = true } }
            } label: { Image(systemName: "ellipsis").foregroundStyle(PGColor.muted).frame(width: 44, height: 32, alignment: .trailing) }
                .accessibilityLabel("Comment options")
        }
        .padding(.leading, comment.parentId == nil ? 0 : 28)
        .confirmationDialog("Delete this comment?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete comment", role: .destructive) { Task { await model.deleteComment(comment) } }
        } message: { Text("Replies to it are deleted too.") }
    }
}

private struct SocialCommentEditor: View {
    let comment: SocialComment
    @EnvironmentObject private var model: SocialModel
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false

    init(comment: SocialComment) { self.comment = comment; _text = State(initialValue: comment.text) }

    var body: some View {
        NavigationStack {
            PGForm { TextEditor(text: $text).frame(minHeight: 120).font(PGFont.body()).scrollContentBackground(.hidden).accessibilityLabel("Comment text") }
                .navigationTitle("Edit comment").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            Task { saving = true; if await model.updateComment(comment, text: text) { dismiss() }; saving = false }
                        }
                        .fontWeight(.semibold).disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
        .environment(\.pgTabBarInset, 0)
        .socialAlert(inSheet: true)
    }
}

// MARK: Writing a post

struct SocialPostEditor: View {
    @EnvironmentObject private var app: ProgressaModel
    @EnvironmentObject private var model: SocialModel
    @Environment(\.dismiss) private var dismiss
    /// Set to change the text of a post; the rest of it stays as it was shared.
    let post: SocialPost?
    @State private var draft: SocialPostDraft
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var preview: UIImage?
    @State private var photoFailed = false
    @State private var saving = false

    init(post: SocialPost? = nil, workoutId: String? = nil) {
        self.post = post
        _draft = State(initialValue: SocialPostDraft(text: post?.text ?? "", workoutId: workoutId))
    }

    private var isPrivateProfile: Bool { app.profile?.profileVisibility != "public" }
    private var canSave: Bool {
        guard let post else { return draft.canPost }
        return draft.cleanText.unicodeScalars.count <= SocialPostDraft.maxLength && (!draft.cleanText.isEmpty || post.hasAttachment)
    }
    /// The latest finished workouts with sets in them.
    private var workouts: [ProgressaWorkout] {
        Array(app.workouts.filter { !$0.isInProgress && $0.exercises.contains { !$0.sets.isEmpty } }.prefix(15))
    }

    var body: some View {
        NavigationStack {
            PGForm {
                Section {
                    TextField("What do you want to share?", text: $draft.text, axis: .vertical)
                        .lineLimit(5...14).font(PGFont.body()).accessibilityLabel("Post text")
                } footer: {
                    let left = SocialPostDraft.maxLength - draft.cleanText.unicodeScalars.count
                    if left < 200 { Text(left >= 0 ? "\(left) characters left" : "\(-left) characters too many").foregroundStyle(left >= 0 ? PGColor.muted : PGColor.danger) }
                }
                if post == nil {
                    attachments
                    audience
                }
            }
            .navigationTitle(post == nil ? (draft.workoutId == nil ? "New post" : "Share workout") : "Edit post")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button(post == nil ? "Post" : "Save") { Task { await save() } }.fontWeight(.semibold).disabled(!canSave)
                    }
                }
            }
            .onChange(of: selectedPhoto) { item in Task { await load(item) } }
        }
        .environment(\.pgTabBarInset, 0)
        .socialAlert(inSheet: true)
    }

    private var attachments: some View {
        Section {
            if let preview {
                Image(uiImage: preview).resizable().scaledToFill().frame(maxWidth: .infinity).frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
                    .accessibilityLabel("Chosen photo")
                Button("Remove photo", role: .destructive) { self.preview = nil; draft.photo = nil; selectedPhoto = nil }
            } else {
                PhotosPicker(selection: $selectedPhoto, matching: .images) { Label("Add photo", systemImage: "photo") }
            }
            if photoFailed { Text("This photo could not be opened. Choose another one.").font(PGFont.caption()).foregroundStyle(PGColor.danger) }
            if let id = draft.workoutId, let workout = app.workout(id: id) {
                HStack {
                    Label(workout.title, systemImage: "dumbbell").foregroundStyle(PGColor.ink)
                    Spacer()
                    Text("\(workout.exercises.count) exercise\(workout.exercises.count == 1 ? "" : "s")").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                }
                Button("Remove workout", role: .destructive) { draft.workoutId = nil }
            } else if !workouts.isEmpty {
                Menu {
                    ForEach(workouts) { workout in
                        Button("\(workout.title), \((workout.startedAt ?? workout.createdAt).formatted(date: .abbreviated, time: .omitted))") { draft.workoutId = workout.id }
                    }
                } label: { Label("Add workout", systemImage: "dumbbell") }
            }
        } footer: {
            if draft.workoutId != nil { Text("Your exercises, sets, weights and reps are shared as they are now.").foregroundStyle(PGColor.muted) }
        }
    }

    private var audience: some View {
        Section {
            PGChoiceRow(title: isPrivateProfile ? "Followers" : "Everyone", subtitle: isPrivateProfile ? "People you approved" : "Anyone on Progressa",
                        systemImage: isPrivateProfile ? "person.2" : "globe", isSelected: draft.visibility == .everyone) { draft.visibility = .everyone }
            PGChoiceRow(title: "Friends", subtitle: "People you follow who follow you back", systemImage: "person.2.fill",
                        isSelected: draft.visibility == .friends) { draft.visibility = .friends }
            PGChoiceRow(title: "Only me", systemImage: "lock", isSelected: draft.visibility == .onlyMe) { draft.visibility = .onlyMe }
        } header: { Text("Who can see it").pgHeader() }
    }

    private func save() async {
        saving = true
        let done: Bool
        if let post { done = await model.updatePost(post, text: draft.text) } else { done = await model.createPost(draft) }
        saving = false
        if done { dismiss() }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        photoFailed = false
        guard let data = try? await item.loadTransferable(type: Data.self), let photo = PostPhoto.jpeg(from: data) else { photoFailed = true; return }
        draft.photo = photo
        preview = UIImage(data: photo)
    }
}

enum PostPhoto {
    /// Smaller, and drawn again: the place and camera that were stored in the original stay on this phone.
    static func jpeg(from data: Data, maxSide: CGFloat = 1600) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let scale = min(maxSide / max(pixels.width, pixels.height), 1)
        let size = CGSize(width: (pixels.width * scale).rounded(), height: (pixels.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
