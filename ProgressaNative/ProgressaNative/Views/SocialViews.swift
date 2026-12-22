import SwiftUI
import MapKit

struct ProgressaFeedView: View {
    @EnvironmentObject private var app: ProgressaModel
    @StateObject private var model = SocialModel()
    @State private var showingComposer = false
    @State private var showingSearch = false

    var body: some View {
        PGList {
            Picker("Feed", selection: Binding(
                get: { model.mode }, set: { value in Task { await model.select(value) } }
            )) {
                ForEach(FeedMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .pgPlainRow()

            if case let .cached(savedAt) = model.syncState {
                Label(savedAt.map { "Offline copy from \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Offline copy", systemImage: "icloud.slash")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    .pgPlainRow()
            }

            ForEach(model.posts) { post in
                SocialPostRow(post: post, model: model).pgPlainRow()
            }
        }
        .overlay { if model.posts.isEmpty && !model.isLoading { SocialEmptyState() } }
        .navigationTitle("Feed")
        .refreshable { await model.refresh() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showingSearch = true } label: { Label("Find people", systemImage: "magnifyingglass") }
                Button { showingComposer = true } label: { Label("New post", systemImage: "square.and.pencil") }
            }
        }
        .sheet(isPresented: $showingComposer) { SocialPostEditor(model: model) }
        .sheet(isPresented: $showingSearch) { SocialSearchView(model: model) }
        .alert("Progressa", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
        .task(id: app.session?.userId) { if let session = app.session { await model.configure(session: session) } }
    }
}

private struct SocialPostRow: View {
    let post: SocialPost
    @ObservedObject var model: SocialModel
    @State private var showingDetail = false
    @Environment(\.pgAccent) private var accent

    var body: some View {
        PGCard {
            SocialPostContent(post: post, model: model, onOpen: { showingDetail = true })
            HStack(spacing: PGSpacing.sm) {
                let liked = model.likedPostIDs.contains(post.id)
                Button { Task { await model.toggleLike(post) } } label: {
                    Label("\(post.likeCount) like\(post.likeCount == 1 ? "" : "s")", systemImage: liked ? "heart.fill" : "heart")
                }
                .buttonStyle(PGSecondaryButtonStyle(tint: liked ? accent.text : nil))
                .accessibilityAddTraits(liked ? .isSelected : [])
                Button { showingDetail = true } label: {
                    Label("\(post.commentsCount) comment\(post.commentsCount == 1 ? "" : "s")", systemImage: "bubble.left")
                }
                .buttonStyle(.pgSecondary)
            }
        }
        .task { await model.loadLikeStatus(post) }
        .sheet(isPresented: $showingDetail) { SocialPostDetailView(post: post, model: model) }
    }
}

/// Shared author header + text + workout card, used by both the feed row and the
/// Twitter-style detail view. When `onOpen` is set the body is tappable to open detail.
private struct SocialPostContent: View {
    let post: SocialPost
    @ObservedObject var model: SocialModel
    var onOpen: (() -> Void)? = nil
    @State private var editing = false
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.lg) {
            HStack {
                NavigationLink { SocialProfileView(user: author, model: model) } label: {
                    HStack(spacing: PGSpacing.md) {
                        ProgressaAvatarView(path: post.avatarPath, fallback: post.authorName, session: model.activeSession, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(post.authorName).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                            Text(post.createdAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                                .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                        }
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                if model.isMine(post) {
                    Menu {
                        Button("Edit") { editing = true }
                        Button("Delete", role: .destructive) { deleting = true }
                    } label: { Image(systemName: "ellipsis") }
                    .buttonStyle(.pgRound)
                    .accessibilityLabel("Edit or delete post")
                }
            }
            postBody
        }
        .sheet(isPresented: $editing) { SocialPostEditor(model: model, post: post) }
        .confirmationDialog("Delete this post?", isPresented: $deleting) {
            Button("Delete post", role: .destructive) { Task { _ = await model.deletePost(post) } }
        }
    }

    @ViewBuilder private var postBody: some View {
        if let onOpen {
            Button(action: onOpen) { bodyContent }.buttonStyle(.plain)
        } else {
            bodyContent
        }
    }

    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let text = post.text {
                Text(text).font(PGFont.body()).foregroundStyle(PGColor.ink).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let share = post.workoutShare { WorkoutShareCard(snapshot: share) }
            else if let title = post.workoutTitle { WorkoutTitleCard(title: title) }
        }.contentShape(Rectangle())
    }

    private var author: SocialUser {
        SocialUser(userId: post.authorId, fullName: post.authorName, handle: post.authorHandle, avatarPath: post.avatarPath, profileVisibility: "public")
    }
}

private struct WorkoutShareCard: View {
    let snapshot: WorkoutShareSnapshot

    /// A workout with logged exercises is a strength ("fitness") workout; anything
    /// without exercise groups is a non-fitness activity rendered as a health card.
    private var isFitness: Bool { !snapshot.groups.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.md) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: isFitness ? "dumbbell" : activityIcon).foregroundStyle(PGColor.muted)
                Text(snapshot.workoutTitle).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink).lineLimit(2)
                Spacer()
                Text(isFitness ? "\(snapshot.groups.count) exercises, \(snapshot.totalSets) sets" : subtitle)
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted).lineLimit(1)
            }
            if isFitness {
                ForEach(snapshot.groups.prefix(3)) { group in
                    HStack {
                        Text(group.exerciseName).lineLimit(1)
                        Spacer()
                        Text(group.sets.isEmpty ? "No sets" : "\(group.sets.count) sets").fontWeight(.semibold)
                    }
                    .font(PGFont.caption()).foregroundStyle(PGColor.ink)
                }
            } else {
                let chips = activityMetrics
                if chips.isEmpty {
                    Text("Activity logged").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                } else {
                    HStack(spacing: 6) { ForEach(chips, id: \.icon) { metric($0.value, icon: $0.icon) } }
                }
                if let heartRate = snapshot.averageHeartRate, heartRate > 0 {
                    Label("Avg \(Int(heartRate)) bpm" + (snapshot.maxHeartRate.map { " · Max \(Int($0))" } ?? ""), systemImage: "heart.fill")
                        .font(PGFont.captionBold()).foregroundStyle(PGColor.heart)
                }
            }
            if !snapshot.routePoints.isEmpty {
                RouteMapView(
                    coordinates: snapshot.routePoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                    height: 140
                )
            }
            if let location = snapshot.location {
                Label(location, systemImage: "location.fill").font(PGFont.caption()).foregroundStyle(PGColor.muted).lineLimit(1)
            }
        }
        .padding(PGSpacing.lg)
        .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
    }

    private var subtitle: String {
        isFitness ? "Strength workout" : (snapshot.activityType ?? "Activity")
    }

    private var activityIcon: String {
        let value = snapshot.activityType?.lowercased() ?? ""
        if value.contains("cycl") || value.contains("bike") { return "bicycle" }
        if value.contains("swim") { return "figure.pool.swim" }
        if value.contains("walk") { return "figure.walk" }
        if value.contains("hik") { return "figure.hiking" }
        if value.contains("yoga") { return "figure.yoga" }
        if value.contains("run") { return "figure.run" }
        return "figure.mixed.cardio"
    }

    private var activityMetrics: [(icon: String, value: String)] {
        var chips: [(icon: String, value: String)] = []
        if let duration = snapshot.durationSeconds, duration > 0 { chips.append(("clock", "\(Int(duration / 60)) min")) }
        if let distanceMeters = snapshot.distanceMeters, distanceMeters > 0 {
            chips.append(("point.topleft.down.to.point.bottomright.curvepath", distance(distanceMeters)))
        }
        if let calories = snapshot.calories, calories > 0 { chips.append(("flame.fill", "\(Int(calories)) kcal")) }
        return chips
    }

    private func distance(_ meters: Double) -> String {
        meters >= 1_000 ? "\((meters / 1_000).formatted(.number.precision(.fractionLength(1)))) km" : "\(Int(meters)) m"
    }
    private func metric(_ value: String, icon: String) -> some View {
        Label(value, systemImage: icon).font(PGFont.captionBold()).foregroundStyle(PGColor.ink)
            .padding(.horizontal, PGSpacing.sm).padding(.vertical, 6)
            .background(PGColor.surface, in: RoundedRectangle(cornerRadius: PGRadius.chip, style: .continuous))
            .lineLimit(1).minimumScaleFactor(0.75)
    }
}

/// Fallback card for a workout post whose snapshot could not be loaded.
private struct WorkoutTitleCard: View {
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "figure.mixed.cardio").foregroundStyle(PGColor.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink).lineLimit(2)
                Text("Activity").font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
            Spacer()
        }
        .padding(PGSpacing.lg)
        .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
    }
}

private struct SocialPostEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: SocialModel
    let post: SocialPost?
    @State private var text: String
    @State private var visibility: String
    @State private var saving = false

    init(model: SocialModel, post: SocialPost? = nil) {
        self.model = model; self.post = post
        _text = State(initialValue: post?.text ?? "")
        _visibility = State(initialValue: post?.visibility ?? "public")
    }

    var body: some View {
        NavigationStack {
            PGForm {
                Section {
                    TextEditor(text: $text).frame(minHeight: 160).font(PGFont.body())
                        .scrollContentBackground(.hidden)
                        .accessibilityLabel("Post text")
                }
                if post == nil {
                    Section {
                        Picker("Visibility", selection: $visibility) {
                            Text("Public").tag("public"); Text("Friends").tag("friends"); Text("Private").tag("private")
                        }
                        .pickerStyle(.segmented)
                    } header: { Text("Who can see it").pgHeader() }
                }
            }
            .navigationTitle(post == nil ? "New post" : "Edit post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            saving = true
                            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            let success = if let post { await model.updatePost(post, text: clean) }
                                else { await model.createPost(text: clean, visibility: visibility) }
                            saving = false
                            if success { dismiss() }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                }
            }
        }
    }
}

private struct SocialSearchView: View {
    @Environment(\.pgAccent) private var accent
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: SocialModel
    @State private var query = ""

    var body: some View {
        NavigationStack {
            PGList { ForEach(model.people) { user in
                NavigationLink { SocialProfileView(user: user, model: model) } label: {
                    HStack(spacing: PGSpacing.md) {
                        ProgressaAvatarView(path: user.avatarPath, fallback: user.fullName, session: model.activeSession, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.fullName).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                            if let handle = user.handle { Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                        }
                        Spacer()
                        followLabel(user)
                    }
                    .padding(.vertical, 4)
                }
                .swipeActions {
                    Button { Task { await model.toggleFollow(user) } } label: { followLabel(user) }.tint(accent.text)
                }
            }
            }
            .navigationTitle("Find people")
            .searchable(text: $query, prompt: "Name or handle")
            .onSubmit(of: .search) { Task { await model.search(query) } }
            .toolbar { Button("Done") { dismiss() } }
            .task { await model.search("") }
        }
    }

    private func followLabel(_ user: SocialUser) -> some View {
        PGTag(model.followStatuses[user.id] == "accepted" ? "Following" : model.followStatuses[user.id] == "requested" ? "Requested" : "Follow",
              accent: model.followStatuses[user.id] == nil || model.followStatuses[user.id] == "none")
    }
}

private struct SocialProfileView: View {
    let user: SocialUser
    @ObservedObject var model: SocialModel

    var body: some View {
        PGList {
            Section {
                VStack(alignment: .leading, spacing: PGSpacing.lg) {
                    HStack(spacing: PGSpacing.lg) {
                        ProgressaAvatarView(path: user.avatarPath, fallback: user.fullName, session: model.activeSession, size: 72)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.fullName).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                            let details = [user.handle.map { "@\($0)" }, user.country].compactMap { $0 }.joined(separator: ", ")
                            if !details.isEmpty { Text(details).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                        }
                    }
                    if !model.isCurrentUser(user) {
                        if model.followStatuses[user.id] == "accepted" || model.followStatuses[user.id] == "requested" {
                            Button(actionTitle) { Task { await model.toggleFollow(user) } }
                                .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                        } else {
                            Button(actionTitle) { Task { await model.toggleFollow(user) } }.buttonStyle(.pgPrimary)
                        }
                    }
                }
                .padding(.vertical, PGSpacing.sm)
            }
            Section {
                NavigationLink {
                    SocialUserListView(title: "Followers", model: model) { await model.followers(of: user.id) }
                } label: { PGNavRow(title: "Followers", systemImage: "person.2") }
                NavigationLink {
                    SocialUserListView(title: "Following", model: model) { await model.following(of: user.id) }
                } label: { PGNavRow(title: "Following", systemImage: "person.2.fill") }
            }
            Section {
                ForEach(model.profilePosts[user.id] ?? []) { post in
                    SocialPostRow(post: post, model: model).pgPlainRow()
                }
            } header: { Text("Posts").pgHeader() }
        }.navigationTitle("Profile").task { await model.loadProfile(user) }
    }

    private var actionTitle: String {
        model.followStatuses[user.id] == "accepted" ? "Unfollow" : model.followStatuses[user.id] == "requested" ? "Cancel request" : "Follow"
    }
}

/// Reusable list of users (followers, following, likers) that links to each profile.
private struct SocialUserListView: View {
    let title: String
    @ObservedObject var model: SocialModel
    let load: () async -> [SocialUser]
    @State private var users: [SocialUser] = []
    @State private var loaded = false

    var body: some View {
        PGList { ForEach(users) { user in
            NavigationLink { SocialProfileView(user: user, model: model) } label: {
                HStack {
                    ProgressaAvatarView(path: user.avatarPath, fallback: user.fullName, session: model.activeSession)
                    VStack(alignment: .leading) {
                        Text(user.fullName)
                        if let handle = user.handle { Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                    }
                }
            }
        }
}
        .overlay {
            if users.isEmpty && loaded {
                Text("Nobody yet").foregroundStyle(PGColor.muted)
            }
        }
        .navigationTitle(title)
        .task { users = await load(); loaded = true }
    }
}

/// Twitter-style detail: the post on top, comments below, with a reply composer.
private struct SocialPostDetailView: View {
    @Environment(\.pgAccent) private var accent
    @Environment(\.dismiss) private var dismiss
    let post: SocialPost
    @ObservedObject var model: SocialModel
    @State private var draft = ""
    @State private var editingComment: SocialComment?
    @State private var editText = ""
    @State private var replyTarget: SocialComment?
    @State private var showingLikers = false

    var body: some View {
        NavigationStack {
            PGList {
                Section {
                    SocialPostContent(post: post, model: model)
                    HStack(spacing: PGSpacing.sm) {
                        let liked = model.likedPostIDs.contains(post.id)
                        Button { Task { await model.toggleLike(post) } } label: {
                            Label(liked ? "Liked" : "Like", systemImage: liked ? "heart.fill" : "heart")
                        }
                        .buttonStyle(PGSecondaryButtonStyle(tint: liked ? accent.text : nil))
                        Button { showingLikers = true } label: { Text("See \(post.likeCount) like\(post.likeCount == 1 ? "" : "s")") }
                            .buttonStyle(.pgSecondary).disabled(post.likeCount == 0)
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                }
                Section {
                    let comments = model.commentsByPost[post.id] ?? []
                    if comments.isEmpty {
                        Text("No comments yet. Start the conversation.").foregroundStyle(PGColor.muted).font(PGFont.caption())
                    }
                    ForEach(comments) { comment in commentRow(comment) }
                } header: {
                    HStack { Text("Comments").pgHeader(); Spacer(); Text("\(post.commentsCount)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    if let replyTarget {
                        HStack {
                            Text("Replying to \(replyTarget.authorHandle.map { "@\($0)" } ?? replyTarget.authorName)")
                                .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                            Spacer()
                            Button { self.replyTarget = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(PGColor.muted) }
                        }
                    }
                    HStack {
                        TextField(replyTarget == nil ? "Write a comment" : "Write a reply", text: $draft, axis: .vertical)
                            .padding(.horizontal, PGSpacing.md).padding(.vertical, 10)
                            .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
                            .accessibilityLabel("Add a comment")
                        Button("Send") {
                            Task {
                                if await model.createComment(postId: post.id, text: draft, parentId: replyTarget?.id) {
                                    draft = ""; replyTarget = nil
                                }
                            }
                        }
                        .buttonStyle(PGSecondaryButtonStyle(tint: accent.text))
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal, PGSpacing.lg).padding(.vertical, PGSpacing.sm)
                .background(PGColor.background.opacity(0.96))
            }
            .navigationTitle("Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented: $showingLikers) {
                NavigationStack {
                    SocialUserListView(title: "Liked by", model: model) { await model.likers(of: post) }
                        .toolbar { Button("Done") { showingLikers = false } }
                }
            }
            .task { await model.loadLikeStatus(post); await model.loadComments(postId: post.id) }
            .sheet(item: $editingComment) { comment in
                NavigationStack {
                    PGForm { TextEditor(text: $editText).frame(minHeight: 120) }
                        .navigationTitle("Edit comment")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editingComment = nil } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Save") { Task { if await model.updateComment(comment, text: editText) { editingComment = nil } } }
                            }
                        }
                }
            }
        }
    }

    private func commentRow(_ comment: SocialComment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ProgressaAvatarView(path: comment.avatarPath, fallback: comment.authorName, session: model.activeSession, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(comment.authorName).font(PGFont.captionBold()).foregroundStyle(PGColor.ink)
                    if let handle = comment.authorHandle { Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                }
                Text(comment.text)
                Text(comment.createdAt.formatted(date: .abbreviated, time: .shortened)).font(PGFont.micro()).foregroundStyle(PGColor.muted)
                HStack(spacing: 16) {
                    Button { Task { await model.toggleCommentLike(comment) } } label: {
                        Label("\(comment.likeCount)", systemImage: comment.isLiked ? "heart.fill" : "heart")
                    }.tint(comment.isLiked ? accent.text : PGColor.muted)
                    Button { replyTarget = comment } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                        .tint(PGColor.muted)
                }.font(PGFont.micro()).buttonStyle(.borderless).padding(.top, 1)
            }
            Spacer()
            if comment.userId == model.activeSession?.userId || post.authorId == model.activeSession?.userId {
                Menu {
                    if comment.userId == model.activeSession?.userId {
                        Button("Edit") { editText = comment.text; editingComment = comment }
                    }
                    Button("Delete", role: .destructive) { Task { await model.deleteComment(comment, post: post) } }
                } label: { Image(systemName: "ellipsis") }
            }
        }.padding(.leading, comment.parentId == nil ? 0 : 28)
    }
}

private struct SocialEmptyState: View {
    var body: some View {
        VStack(spacing: PGSpacing.sm) {
            Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 32)).foregroundStyle(PGColor.muted)
            Text("No posts yet").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            Text("Follow people or write the first post.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
        }
    }
}
