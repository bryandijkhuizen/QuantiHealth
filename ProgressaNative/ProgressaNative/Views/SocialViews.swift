import SwiftUI

// MARK: Getting around

private struct OpenSocialKey: EnvironmentKey { static let defaultValue: (SocialRoute) -> Void = { _ in } }

extension EnvironmentValues {
    /// Opens a post, a person or a list in the current tab.
    var openSocial: (SocialRoute) -> Void {
        get { self[OpenSocialKey.self] }
        set { self[OpenSocialKey.self] = newValue }
    }
}

/// A tab in which every social screen can be opened, also from a notification or a link.
struct SocialStack<Root: View>: View {
    @EnvironmentObject private var app: ProgressaModel
    /// Only one tab answers notifications and links.
    var opensLinks = false
    @ViewBuilder var root: Root
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            root.navigationDestination(for: SocialRoute.self) { SocialDestination(route: $0) }
        }
        .environment(\.openSocial) { path.append($0) }
        // A tapped @handle in a text.
        .environment(\.openURL, OpenURLAction { url in
            guard let route = SocialRoute(url: url) else { return .systemAction }
            path.append(route)
            return .handled
        })
        .onAppear(perform: openLink)
        .onChange(of: app.socialRoute) { _ in openLink() }
    }

    private func openLink() {
        guard opensLinks, let route = app.socialRoute else { return }
        // After this update: a stack that is still appearing ignores what is pushed.
        DispatchQueue.main.async { path.append(route); app.socialRoute = nil }
    }
}

private struct SocialDestination: View {
    let route: SocialRoute

    var body: some View {
        switch route {
        case let .post(id, commentId): SocialPostScreen(postId: id, commentId: commentId)
        case let .person(id): SocialProfileScreen(userId: id)
        case let .handle(handle): SocialProfileScreen(handle: handle)
        case let .people(source): SocialPeopleScreen(source: source)
        case .friends: SocialFriendsScreen()
        case .notifications: ProgressaNotificationsView()
        case .notificationSettings: ProgressaNotificationSettingsView()
        case .reports: SocialReportsScreen()
        }
    }
}

/// The one alert for what went wrong. Put it on the tabs, and on every sheet.
private struct SocialAlert: ViewModifier {
    @EnvironmentObject private var model: SocialModel
    let inSheet: Bool

    func body(content: Content) -> some View {
        content
            .alert("Progressa", isPresented: Binding(
                get: { model.message != nil && (inSheet || model.openSheets == 0) }, set: { if !$0 { model.message = nil } }
            )) { Button("OK") { model.message = nil } } message: { Text(model.message ?? "") }
            .onAppear { if inSheet { model.openSheets += 1 } }
            .onDisappear { if inSheet { model.openSheets -= 1 } }
    }
}

extension View {
    func socialAlert(inSheet: Bool = false) -> some View { modifier(SocialAlert(inSheet: inSheet)) }
}

// MARK: Feed

struct ProgressaFeedView: View {
    @EnvironmentObject private var app: ProgressaModel
    @EnvironmentObject private var model: SocialModel
    @EnvironmentObject private var notifications: ProgressaNotificationModel
    @Environment(\.openSocial) private var openSocial
    @State private var showingComposer = false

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
                Label(savedAt.map { "Offline copy from \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "No connection", systemImage: "icloud.slash")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    .pgPlainRow()
            }

            ForEach(model.posts) { post in
                SocialPostRow(post: post).pgPlainRow()
                    .onAppear { Task { await model.loadMore(after: post) } }
            }
            if model.feed.hasMore { SocialLoadingRow() }
        }
        .overlay {
            if model.posts.isEmpty {
                if model.feed.isLoaded { empty } else if model.isLoading { ProgressView() }
            }
        }
        .navigationTitle("Feed")
        .refreshable { await model.refresh(); await notifications.refreshStatus() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { openSocial(.friends) } label: {
                    SocialBadgeIcon(systemImage: "person.2", count: notifications.status.requests)
                }
                .accessibilityLabel(notifications.status.requests > 0 ? "Friends, \(notifications.status.requests) new requests" : "Friends")
                Button { openSocial(.notifications) } label: {
                    SocialBadgeIcon(systemImage: "bell", count: notifications.status.unread)
                }
                .accessibilityLabel(notifications.status.unread > 0 ? "Notifications, \(notifications.status.unread) unread" : "Notifications")
                Button { showingComposer = true } label: { Label("New post", systemImage: "square.and.pencil") }
            }
        }
        .sheet(isPresented: $showingComposer) { SocialPostEditor() }
        .task(id: app.session?.userId) { if !model.feed.isLoaded { await model.refresh() } }
    }

    private var empty: some View {
        SocialEmptyState(
            systemImage: "bubble.left.and.bubble.right", title: "No posts yet",
            message: model.mode == .following ? "Follow people or write the first post." : "Posts from people on Progressa show up here."
        ) {
            if model.mode == .following { Button("Find friends") { openSocial(.friends) }.buttonStyle(.pgSecondary) }
        }
    }
}

/// A toolbar icon with the number of things that wait.
struct SocialBadgeIcon: View {
    let systemImage: String
    let count: Int
    @Environment(\.pgAccent) private var accent

    var body: some View {
        Image(systemName: systemImage)
            .overlay(alignment: .topTrailing) {
                if count > 0 {
                    Text(count > 99 ? "99+" : "\(count)").font(PGFont.text(11, .semibold)).foregroundStyle(PGColor.onAccent)
                        .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                        .background(accent.color, in: Capsule())
                        .fixedSize().offset(x: 9, y: -8)
                }
            }
    }
}

struct SocialLoadingRow: View {
    var body: some View { ProgressView().frame(maxWidth: .infinity).padding(.vertical, PGSpacing.sm).pgPlainRow() }
}

struct SocialEmptyState<Action: View>: View {
    let systemImage: String
    let title: String
    var message: String? = nil
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: PGSpacing.sm) {
            Image(systemName: systemImage).font(.system(size: 32)).foregroundStyle(PGColor.muted)
            Text(title).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            if let message { Text(message).font(PGFont.caption()).foregroundStyle(PGColor.muted).multilineTextAlignment(.center) }
            action.padding(.top, PGSpacing.sm)
        }
        .padding(.horizontal, PGSpacing.xxl)
    }
}

extension SocialEmptyState where Action == EmptyView {
    init(systemImage: String, title: String, message: String? = nil) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}

// MARK: A post

struct SocialPostRow: View {
    let post: SocialPost
    @EnvironmentObject private var model: SocialModel
    @Environment(\.openSocial) private var openSocial

    var body: some View {
        PGCard {
            SocialPostContent(post: post) { openSocial(.post(post.id)) }
            HStack(spacing: PGSpacing.sm) {
                SocialLikeButton(post: post)
                Button { openSocial(.post(post.id)) } label: {
                    Label("\(post.commentsCount) comment\(post.commentsCount == 1 ? "" : "s")", systemImage: "bubble.left")
                }
                .buttonStyle(.pgSecondary)
            }
        }
    }
}

struct SocialLikeButton: View {
    let post: SocialPost
    @EnvironmentObject private var model: SocialModel
    @Environment(\.pgAccent) private var accent

    var body: some View {
        Button { Task { await model.toggleLike(post.id) } } label: {
            Label("\(post.likeCount) like\(post.likeCount == 1 ? "" : "s")", systemImage: post.isLiked ? "heart.fill" : "heart")
        }
        .buttonStyle(PGSecondaryButtonStyle(tint: post.isLiked ? accent.text : nil))
        .accessibilityAddTraits(post.isLiked ? .isSelected : [])
    }
}

/// Author, text, photo and workout; the same in the feed and on the post's own screen.
struct SocialPostContent: View {
    let post: SocialPost
    var onOpen: (() -> Void)? = nil
    @EnvironmentObject private var app: ProgressaModel
    @Environment(\.openSocial) private var openSocial

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.lg) {
            HStack {
                Button { openSocial(.person(post.authorId)) } label: {
                    HStack(spacing: PGSpacing.md) {
                        ProgressaAvatarView(path: post.avatarPath, fallback: post.authorName, session: app.session, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(post.authorName).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                            HStack(spacing: PGSpacing.xs) {
                                Text(post.createdAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                                if post.visibility != "public" {
                                    Image(systemName: post.visibility == "friends" ? "person.2.fill" : "lock.fill")
                                        .accessibilityLabel(post.visibility == "friends" ? "Friends only" : "Only you")
                                }
                            }
                            .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the profile")
                Spacer()
                SocialPostMenu(post: post)
            }
            if post.isHidden {
                Label("Hidden by an admin. Only you can see this post.", systemImage: "eye.slash")
                    .font(PGFont.caption()).foregroundStyle(PGColor.warning)
            }
            bodyContent.contentShape(Rectangle()).onTapGesture { onOpen?() }
        }
    }

    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: PGSpacing.md) {
            if let text = post.text {
                Text(SocialText.linked(text)).font(PGFont.body()).foregroundStyle(PGColor.ink)
                    .lineLimit(onOpen == nil ? nil : 12).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let path = post.photoPath { SocialPhotoView(path: path) }
            if let share = post.workoutShare { WorkoutShareCard(snapshot: share) }
            else if let title = post.workoutTitle { WorkoutTitleCard(title: title) }
        }
    }
}

/// A photo from the private bucket, through an address that works for an hour.
struct SocialPhotoView: View {
    let path: String
    var height: CGFloat = 280
    @EnvironmentObject private var app: ProgressaModel
    @State private var image: UIImage?
    @State private var failed = false
    /// Photos that were just seen, so scrolling back does not load them again.
    private static let seen: NSCache<NSString, UIImage> = { let cache = NSCache<NSString, UIImage>(); cache.countLimit = 30; return cache }()

    var body: some View {
        // The size is known before the photo is there, so the feed does not jump.
        PGColor.surfaceRaised.frame(maxWidth: .infinity).frame(height: height)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else if failed { missing } else { ProgressView() }
            }
            .clipShape(RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
            .contentShape(Rectangle()) // a tall photo would otherwise take taps above and below it
            .accessibilityElement().accessibilityLabel("Photo").accessibilityAddTraits(.isImage)
            .task(id: path) { await load() }
    }

    private func load() async {
        if let known = Self.seen.object(forKey: path as NSString) { image = known; return }
        guard let session = app.session else { return }
        do {
            let url = try await ProgressaAvatarService.shared.signedURL(bucket: ProgressaAvatarService.postPhotos, path: path, session: session)
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let photo = await UIImage(data: data)?.byPreparingForDisplay() else { throw URLError(.cannotDecodeContentData) }
            Self.seen.setObject(photo, forKey: path as NSString)
            image = photo
        } catch { failed = !Task.isCancelled }
    }

    private var missing: some View { Image(systemName: "photo").font(.system(size: 28)).foregroundStyle(PGColor.muted) }
}

struct WorkoutShareCard: View {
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
                if snapshot.groups.count > 3 {
                    Text("And \(snapshot.groups.count - 3) more").font(PGFont.caption()).foregroundStyle(PGColor.muted)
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
struct WorkoutTitleCard: View {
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
