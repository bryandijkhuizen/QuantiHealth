import SwiftUI

/// Edit and delete for your own post; report, mute and block for someone else's.
struct SocialPostMenu: View {
    let post: SocialPost
    @EnvironmentObject private var model: SocialModel
    @State private var editing = false
    @State private var deleting = false
    @State private var reporting = false
    @State private var blocking = false

    var body: some View {
        Menu {
            if model.isMine(post) {
                Button("Edit", systemImage: "pencil") { editing = true }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }
            } else {
                Button("Report post", systemImage: "flag") { reporting = true }
                Button("Mute \(post.authorName)", systemImage: "speaker.slash") { Task { await model.setMuted(true, userId: post.authorId) } }
                Button("Block \(post.authorName)", systemImage: "hand.raised", role: .destructive) { blocking = true }
            }
        } label: { Image(systemName: "ellipsis") }
            .buttonStyle(.pgRound)
            .accessibilityLabel("Post options")
            .sheet(isPresented: $editing) { SocialPostEditor(post: post) }
            .sheet(isPresented: $reporting) { SocialReportSheet(target: .post(post)) }
            .confirmationDialog("Delete this post?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete post", role: .destructive) { Task { _ = await model.deletePost(post) } }
            } message: { Text("Its photo, likes and comments are deleted too.") }
            .modifier(SocialBlockDialog(isPresented: $blocking, userId: post.authorId, name: post.authorName))
    }
}

struct SocialBlockDialog: ViewModifier {
    @EnvironmentObject private var model: SocialModel
    @Binding var isPresented: Bool
    let userId: String
    let name: String

    func body(content: Content) -> some View {
        content.confirmationDialog("Block \(name)?", isPresented: $isPresented, titleVisibility: .visible) {
            Button("Block", role: .destructive) { Task { _ = await model.setBlocked(true, userId: userId) } }
        } message: { Text("You no longer see each other's profile, posts and comments, and you stop following each other. They are not told.") }
    }
}

struct SocialReportSheet: View {
    let target: SocialReportTarget
    @EnvironmentObject private var model: SocialModel
    @Environment(\.dismiss) private var dismiss
    @State private var reason: SocialReportReason?
    @State private var details = ""
    @State private var sending = false
    @State private var sent = false
    @State private var blocked = false

    var body: some View {
        NavigationStack {
            PGForm {
                if sent { thanks } else { form }
            }
            .navigationTitle("Report \(target.kind == "user" ? "person" : target.kind)").navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(sending)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if !sent { Button("Cancel") { dismiss() }.disabled(sending) } }
                ToolbarItem(placement: .confirmationAction) { if sent { Button("Done") { dismiss() } } }
            }
        }
        .environment(\.pgTabBarInset, 0)
        .socialAlert(inSheet: true)
    }

    @ViewBuilder private var form: some View {
        Section {
            ForEach(SocialReportReason.allCases) { item in PGChoiceRow(title: item.title, isSelected: reason == item) { reason = item } }
        } header: { Text("What is wrong?").pgHeader() }
        Section {
            TextField("Anything we should know? (optional)", text: $details, axis: .vertical).lineLimit(3...6)
        } footer: { Text("Only the Progressa team sees your report. \(target.author.name) never hears who reported.").foregroundStyle(PGColor.muted) }
        Section {
            Button {
                guard let reason else { return }
                Task { sending = true; sent = await model.report(target, reason: reason, details: String(details.prefix(1000))); sending = false }
            } label: { HStack { if sending { ProgressView().tint(PGColor.onAccent) }; Text("Send report") } }
                .buttonStyle(.pgPrimary).disabled(reason == nil || sending)
        }.pgPlainRow()
    }

    @ViewBuilder private var thanks: some View {
        PGBanner(title: "Thank you", message: "We will look at your report as soon as we can. You then get a message under Notifications.", systemImage: "checkmark.circle").pgPlainRow()
        if target.author.id != model.userId {
            Section {
                if blocked { Label("\(target.author.name) is blocked", systemImage: "hand.raised").foregroundStyle(PGColor.muted) }
                else {
                    Button("Block \(target.author.name)", role: .destructive) { Task { blocked = await model.setBlocked(true, userId: target.author.id) } }
                        .buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
                }
            } footer: { Text("You then no longer see each other.").foregroundStyle(PGColor.muted) }
        }
    }
}

// MARK: Admins

struct SocialReportsScreen: View {
    @EnvironmentObject private var model: SocialModel
    @State private var showsOpen = true
    @State private var reports: [SocialReport]?
    @State private var hasMore = false

    var body: some View {
        PGList {
            Picker("Reports", selection: $showsOpen) { Text("Open").tag(true); Text("Handled").tag(false) }.pickerStyle(.segmented).pgPlainRow()
            ForEach(reports ?? []) { report in
                SocialReportCard(report: report) { hide in
                    // Handled: it moves to the other list.
                    if await model.moderate(report, hide: hide) { await load() }
                }
                .pgPlainRow()
                .onAppear { if hasMore, report.id == reports?.last?.id { Task { await loadMore() } } }
            }
            if hasMore { SocialLoadingRow() }
        }
        .overlay {
            if reports == nil { ProgressView() }
            else if reports?.isEmpty == true { SocialEmptyState(systemImage: "checkmark.shield", title: showsOpen ? "No open reports" : "No handled reports") }
        }
        .navigationTitle("Reports").navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: showsOpen) { reports = nil; await load() }
    }

    private func load() async {
        let open = showsOpen
        let page = await model.loadReports(open: open)
        guard open == showsOpen else { return }
        reports = page ?? reports ?? []
        hasMore = page?.count == SocialPage.reports
    }

    private func loadMore() async {
        let open = showsOpen
        guard let shown = reports, let page = await model.loadReports(open: open, offset: shown.count), open == showsOpen, reports == shown else { return }
        let known = Set(shown.map(\.id))
        reports = shown + page.filter { !known.contains($0.id) }
        hasMore = page.count == SocialPage.reports
    }
}

private struct SocialReportCard: View {
    let report: SocialReport
    /// True hides it, false leaves it or brings it back.
    let onDecide: (Bool) async -> Void
    @EnvironmentObject private var app: ProgressaModel
    @Environment(\.openSocial) private var openSocial
    @State private var deciding = false
    @State private var confirmingHide = false

    private var isPerson: Bool { report.kind == "user" }
    private var isHidden: Bool { report.status == "hidden" }

    var body: some View {
        PGCard {
            HStack {
                PGTag(isPerson ? "Person" : report.kind.capitalized)
                if report.status != "open" { PGTag(isHidden ? "Hidden" : "Dismissed") }
                if report.isGone { PGTag("Deleted") }
                Spacer()
                Text(report.latestAt.formatted(date: .abbreviated, time: .shortened)).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
            Button { openSocial(.person(report.userId)) } label: {
                HStack(spacing: PGSpacing.md) {
                    ProgressaAvatarView(path: report.userAvatarPath, fallback: report.userName, session: app.session, size: 34)
                    Text(report.userName).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                    if let handle = report.userHandle { Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !isPerson, let text = report.reportedText { Text(text).font(PGFont.body()).foregroundStyle(PGColor.ink) }
            if !isPerson, !report.isGone, let now = report.currentText, now != report.reportedText {
                Text("Changed since: \(now)").font(PGFont.caption()).foregroundStyle(PGColor.warning)
            }
            if let photo = report.photoPath { SocialPhotoView(path: photo, height: 200) }
            Text("\(report.count) report\(report.count == 1 ? "" : "s"): " + report.reasons.map { SocialReportReason(rawValue: $0)?.title ?? $0 }.joined(separator: ", "))
                .font(PGFont.captionBold()).foregroundStyle(PGColor.ink)
            ForEach(Array(report.details.enumerated()), id: \.offset) { Text("“\($0.element)”").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
            HStack(spacing: PGSpacing.sm) {
                if !isHidden {
                    Button(isPerson ? "Hide person" : "Hide", role: .destructive) { confirmingHide = true }
                        .buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
                }
                if report.status != "dismissed" {
                    Button(isHidden ? "Show again" : "Dismiss") { decide(false) }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                }
            }
            .disabled(deciding)
        }
        .confirmationDialog(isPerson ? "Hide \(report.userName)?" : "Hide this \(report.kind)?", isPresented: $confirmingHide, titleVisibility: .visible) {
            Button("Hide", role: .destructive) { decide(true) }
        } message: {
            Text(isPerson ? "Everything of this person disappears for others, and they can no longer post." : "Only its author still sees it. You can bring it back under Handled.")
        }
    }

    private func decide(_ hide: Bool) {
        deciding = true
        Task { await onDecide(hide); deciding = false }
    }
}
