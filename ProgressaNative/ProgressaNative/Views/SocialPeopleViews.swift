import SwiftUI

// MARK: Rows

struct SocialPersonRow: View {
    let person: SocialPerson
    /// The list of requests answers them; the lists of blocked and muted people undo that.
    var kind: SocialPeopleKind? = nil
    @EnvironmentObject private var app: ProgressaModel
    @EnvironmentObject private var model: SocialModel
    @Environment(\.openSocial) private var openSocial

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.sm) {
            HStack(spacing: PGSpacing.md) {
                Button { openSocial(.person(person.id)) } label: {
                    HStack(spacing: PGSpacing.md) {
                        ProgressaAvatarView(path: person.avatarPath, fallback: person.fullName, session: app.session, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(person.fullName).font(PGFont.headline()).foregroundStyle(PGColor.ink).lineLimit(1)
                            if let handle = person.handle { Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !isRequest { action }
            }
            if isRequest { SocialRequestButtons(person: person) }
        }
        .padding(.vertical, 4)
    }

    private var isRequest: Bool { kind == .incoming && person.followsMe == .requested }

    @ViewBuilder private var action: some View {
        if person.id == model.userId { PGTag("You") }
        else if person.isBlocked {
            Button("Unblock") { Task { _ = await model.setBlocked(false, userId: person.id) } }.buttonStyle(.pgSecondary)
        } else if kind == .muted, person.isMuted {
            Button("Unmute") { Task { await model.setMuted(false, userId: person.id) } }.buttonStyle(.pgSecondary)
        } else if person.isFriend { PGTag("Friends", accent: true) }
        else if person.follow == .accepted { PGTag("Following") }
        else if let follow = person.follow { SocialFollowButton(person: person, follow: follow) }
    }
}

private struct SocialFollowButton: View {
    let person: SocialPerson
    let follow: FollowStatus
    @EnvironmentObject private var model: SocialModel
    @Environment(\.pgAccent) private var accent

    var body: some View {
        Button(follow == .requested ? "Requested" : person.followsMe == .accepted ? "Follow back" : "Follow") { Task { await model.toggleFollow(person) } }
            .buttonStyle(PGSecondaryButtonStyle(tint: follow == .requested ? PGColor.muted : accent.text))
            .accessibilityHint(follow == .requested ? "Cancels your request" : "")
    }
}

struct SocialRequestButtons: View {
    let person: SocialPerson
    @EnvironmentObject private var model: SocialModel

    var body: some View {
        HStack(spacing: PGSpacing.sm) {
            Button("Accept") { Task { await model.respond(to: person, accept: true) } }.buttonStyle(.pgPrimary)
            Button("Decline") { Task { await model.respond(to: person, accept: false) } }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
        }
    }
}

// MARK: Lists

/// Friends, followers, who liked a post, blocked people and so on.
struct SocialPeopleScreen: View {
    let source: SocialPeopleSource
    @EnvironmentObject private var model: SocialModel
    @State private var ids: [String]?
    @State private var hasMore = false

    private var kind: SocialPeopleKind? { if case let .list(kind, _) = source { return kind }; return nil }

    var body: some View {
        PGList {
            ForEach((ids ?? []).compactMap { model.people[$0] }) { person in
                SocialPersonRow(person: person, kind: kind)
                    .onAppear { if hasMore, person.id == ids?.last { Task { await loadMore() } } }
            }
            if hasMore { SocialLoadingRow() }
        }
        .overlay {
            if ids == nil { ProgressView() }
            else if ids?.isEmpty == true { SocialEmptyState(systemImage: "person.2", title: "Nobody yet") }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { if ids == nil { await load() } }
    }

    private var title: String {
        switch kind {
        case .friends: return "Friends"
        case .followers: return "Followers"
        case .following: return "Following"
        case .incoming: return "Follow requests"
        case .outgoing: return "Sent requests"
        case .blocked: return "Blocked people"
        case .muted: return "Muted people"
        case .suggestions, .search: return "People"
        case nil: return "Liked by"
        }
    }

    private func load() async {
        let found = await model.loadPeople(source)
        ids = found ?? ids ?? []
        hasMore = kind != nil && found?.count == SocialPage.people
    }

    private func loadMore() async {
        guard let shown = ids else { return }
        guard let next = await model.loadPeople(source, offset: shown.count), ids == shown else { return }
        ids = shown + next.filter { !shown.contains($0) }
        hasMore = next.count == SocialPage.people
    }
}

/// Everything to find people and answer them, in one place.
struct SocialFriendsScreen: View {
    @EnvironmentObject private var app: ProgressaModel
    @EnvironmentObject private var model: SocialModel
    @Environment(\.openSocial) private var openSocial
    @State private var query = ""
    @State private var found: [String] = []
    @State private var searched: String?
    @State private var hasMore = false
    @State private var incoming: [String] = []
    @State private var friends: [String] = []
    @State private var suggestions: [String] = []
    @State private var isLoaded = false

    private var cleanQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        PGList {
            if cleanQuery.isEmpty { overview } else { results }
        }
        .overlay {
            if !cleanQuery.isEmpty, found.isEmpty, searched == cleanQuery {
                SocialEmptyState(systemImage: "magnifyingglass", title: "Nobody found", message: "Try another name or handle.")
            } else if cleanQuery.isEmpty, !isLoaded { ProgressView() }
        }
        .navigationTitle("Friends")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name or handle")
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .refreshable { await load() }
        .task { await load() }
        .task(id: cleanQuery) { await search() }
    }

    @ViewBuilder private var overview: some View {
        Section {
            if let handle = app.profile?.handle, let link = SocialText.inviteURL(handle: handle) {
                ShareLink(item: link, message: Text("Train with me on Progressa")) {
                    PGNavRow(title: "Invite friends", subtitle: "Share your link", systemImage: "square.and.arrow.up")
                }
            } else {
                PGNavRow(title: "Invite friends", subtitle: "Choose a handle first: Me, Profile & account", systemImage: "square.and.arrow.up", tint: PGColor.muted)
            }
            Button { openSocial(.people(.list(.outgoing))) } label: { PGNavRow(title: "Sent requests", subtitle: "People who still have to answer you", systemImage: "paperplane") }
        }
        if !incoming.isEmpty { people("Follow requests", incoming, kind: .incoming) }
        if !friends.isEmpty { people("Your friends", friends, kind: .friends) }
        if !suggestions.isEmpty { people("Suggestions", suggestions, kind: .suggestions) }
    }

    private func people(_ title: String, _ ids: [String], kind: SocialPeopleKind) -> some View {
        Section {
            ForEach(ids.compactMap { model.people[$0] }) { SocialPersonRow(person: $0, kind: kind) }
            if ids.count == SocialPage.people, kind != .suggestions {
                Button("See all") { openSocial(.people(.list(kind))) }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
            }
        } header: { Text(title).pgHeader() }
    }

    @ViewBuilder private var results: some View {
        ForEach(found.compactMap { model.people[$0] }) { person in
            SocialPersonRow(person: person)
                .onAppear { if hasMore, person.id == found.last { Task { await searchMore() } } }
        }
        if hasMore { SocialLoadingRow() }
    }

    private func load() async {
        async let requests = model.loadPeople(.list(.incoming))
        async let mine = model.loadPeople(.list(.friends))
        async let others = model.loadPeople(.list(.suggestions))
        let loaded = await (requests, mine, others)
        incoming = loaded.0 ?? incoming; friends = loaded.1 ?? friends; suggestions = loaded.2 ?? suggestions
        isLoaded = true
    }

    private func search() async {
        let text = cleanQuery
        guard !text.isEmpty else { found = []; searched = nil; hasMore = false; return }
        // Wait for a pause in typing; a new letter cancels this.
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        guard let ids = await model.loadPeople(.list(.search), query: text), !Task.isCancelled else { return }
        found = ids; searched = text; hasMore = ids.count == SocialPage.people
    }

    private func searchMore() async {
        let text = cleanQuery, shown = found
        guard let next = await model.loadPeople(.list(.search), query: text, offset: shown.count), text == cleanQuery, found == shown else { return }
        found += next.filter { !shown.contains($0) }
        hasMore = next.count == SocialPage.people
    }
}

// MARK: Profile

struct SocialProfileScreen: View {
    /// One of these; an invite link only knows the handle.
    var userId: String? = nil
    var handle: String? = nil
    @EnvironmentObject private var app: ProgressaModel
    @EnvironmentObject private var model: SocialModel
    @Environment(\.openSocial) private var openSocial
    @State private var profile: SocialProfile?
    @State private var result: LoadState = .loading
    @State private var reporting: SocialReportTarget?
    @State private var confirmingBlock = false
    @State private var confirmingUnfollow = false
    @State private var confirmingRemoval = false

    private enum LoadState { case loading, loaded, missing, failed }

    private var person: SocialPerson? { profile.map { model.people[$0.person.id] ?? $0.person } }
    private var isMe: Bool { person?.id == model.userId }

    var body: some View {
        PGList {
            if let profile, let person {
                Section { header(profile, person) }
                if person.isBlocked { EmptyView() }
                else if profile.canView { posts(person) }
                else {
                    SocialEmptyState(systemImage: "lock", title: "This profile is private",
                                     message: person.follow == .requested ? "Your request is waiting for an answer." : "Follow \(person.fullName) to see their posts.")
                        .frame(maxWidth: .infinity).padding(.vertical, PGSpacing.xl).pgPlainRow()
                }
            }
        }
        .overlay {
            switch result {
            case .loading where profile == nil: ProgressView()
            case .missing: SocialEmptyState(systemImage: "person.slash", title: "Profile not available", message: "This person is not on Progressa, or not visible to you.")
            case .failed where profile == nil: SocialEmptyState(systemImage: "wifi.slash", title: "Profile not loaded") { Button("Try again") { Task { await load() } }.buttonStyle(.pgSecondary) }
            default: EmptyView()
            }
        }
        .navigationTitle(isMe ? "My profile" : "Profile").navigationBarTitleDisplayMode(.inline)
        .toolbar { if let person { menu(person) } }
        .refreshable { await load() }
        .task { if profile == nil { await load() } }
        // Following or blocking changes the counts, and what may be seen.
        .onChange(of: person?.follow) { [old = person?.follow] _ in if old != nil { Task { await load() } } }
        .onChange(of: person?.isBlocked) { [old = person?.isBlocked] _ in if old != nil { Task { await load() } } }
        .sheet(item: $reporting) { SocialReportSheet(target: $0) }
        .modifier(SocialBlockDialog(isPresented: $confirmingBlock, userId: person?.id ?? "", name: person?.fullName ?? ""))
        .confirmationDialog("Stop following?", isPresented: $confirmingUnfollow, titleVisibility: .visible) {
            Button("Unfollow", role: .destructive) { if let person { Task { await model.toggleFollow(person) } } }
        } message: { if person?.isPrivate == true { Text("To follow again you need a new approval.") } }
        .confirmationDialog("Remove this follower?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Remove follower", role: .destructive) { if let person { Task { await model.respond(to: person, accept: false) } } }
        } message: { Text("They are not told.") }
    }

    private func load() async {
        switch await model.loadProfile(userId: profile?.person.id ?? userId, handle: handle) {
        case let .found(value):
            profile = value; result = .loaded
            if value.canView, !value.person.isBlocked { await model.loadProfilePosts(value.person.id) }
        case .missing: profile = nil; result = .missing
        case .failed: result = .failed
        }
    }

    private func header(_ profile: SocialProfile, _ person: SocialPerson) -> some View {
        VStack(alignment: .leading, spacing: PGSpacing.lg) {
            HStack(spacing: PGSpacing.lg) {
                ProgressaAvatarView(path: person.avatarPath, fallback: person.fullName, session: app.session, size: 72)
                VStack(alignment: .leading, spacing: PGSpacing.xs) {
                    Text(person.fullName).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                    if let handle = person.handle { Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                    HStack(spacing: PGSpacing.xs) {
                        if person.isFriend { PGTag("Friends", accent: true) } else if person.followsMe == .accepted, !isMe { PGTag("Follows you") }
                        if person.isPrivate { PGTag("Private") }
                        if person.isMuted { PGTag("Muted") }
                    }
                }
            }
            if !person.isBlocked {
                HStack {
                    count("Followers", profile.followers, .followers, profile, person)
                    count("Following", profile.following, .following, profile, person)
                }
            }
            if person.isBlocked {
                Text("You blocked \(person.fullName). You do not see each other.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                Button("Unblock") { Task { _ = await model.setBlocked(false, userId: person.id) } }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
            } else if !isMe {
                if person.followsMe == .requested {
                    Text("\(person.fullName) wants to follow you").font(PGFont.captionBold()).foregroundStyle(PGColor.ink)
                    SocialRequestButtons(person: person)
                }
                switch person.follow {
                case .accepted: Button("Following") { confirmingUnfollow = true }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).accessibilityHint("Stops following")
                case .requested: Button("Cancel request") { Task { await model.toggleFollow(person) } }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                default: Button(person.followsMe == .accepted ? "Follow back" : "Follow") { Task { await model.toggleFollow(person) } }.buttonStyle(.pgPrimary)
                }
            }
        }
        .padding(.vertical, PGSpacing.sm)
        .buttonStyle(.borderless)
    }

    private func count(_ title: String, _ value: Int, _ kind: SocialPeopleKind, _ profile: SocialProfile, _ person: SocialPerson) -> some View {
        Button { openSocial(.people(.list(kind, of: person.id))) } label: { PGStat(label: title, value: "\(value)") }
            .buttonStyle(.plain).disabled(!profile.canView).accessibilityHint("Shows the list")
    }

    @ViewBuilder private func posts(_ person: SocialPerson) -> some View {
        Section {
            let posts = model.posts(of: person.id)
            ForEach(posts) { post in
                SocialPostRow(post: post).pgPlainRow()
                    .onAppear { Task { await model.loadMoreProfilePosts(person.id, after: post) } }
            }
            if model.profileFeeds[person.id]?.hasMore == true { SocialLoadingRow() }
            if posts.isEmpty, model.profileFeeds[person.id]?.isLoaded == true {
                Text("No posts yet").font(PGFont.caption()).foregroundStyle(PGColor.muted).pgPlainRow()
            }
        } header: { Text("Posts").pgHeader() }
    }

    private func menu(_ person: SocialPerson) -> some View {
        Menu {
            if let handle = person.handle, let link = SocialText.inviteURL(handle: handle) { ShareLink(item: link) { Label("Share profile", systemImage: "square.and.arrow.up") } }
            if !isMe {
                if !person.isBlocked {
                    Button(person.isMuted ? "Unmute" : "Mute", systemImage: person.isMuted ? "speaker.wave.2" : "speaker.slash") {
                        Task { await model.setMuted(!person.isMuted, userId: person.id) }
                    }
                    if person.followsMe == .accepted { Button("Remove follower", systemImage: "person.badge.minus") { confirmingRemoval = true } }
                }
                Button("Report", systemImage: "flag") { reporting = .user(person) }
                if person.isBlocked { Button("Unblock", systemImage: "hand.raised.slash") { Task { _ = await model.setBlocked(false, userId: person.id) } } }
                else { Button("Block", systemImage: "hand.raised", role: .destructive) { confirmingBlock = true } }
            }
        } label: { Image(systemName: "ellipsis").accessibilityLabel("Profile options") }
    }
}
