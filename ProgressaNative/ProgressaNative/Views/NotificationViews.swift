import SwiftUI

struct ProgressaNotificationsView: View {
    @EnvironmentObject private var app: ProgressaModel
    @Environment(\.pgAccent) private var accent
    @StateObject private var model = ProgressaNotificationModel()

    var body: some View {
        PGList {
            ForEach(model.notifications) { notification in
                HStack(alignment: .top, spacing: 12) {
                    ProgressaAvatarView(
                        path: notification.actorAvatarPath, fallback: notification.actorName,
                        session: app.session
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(notification.actorName).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                            if let handle = notification.actorHandle { Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                        }
                        Text(notification.message).foregroundStyle(PGColor.muted)
                        Text(notification.createdAt.formatted(date: .abbreviated, time: .shortened)).font(PGFont.micro()).foregroundStyle(PGColor.muted)
                        if notification.isFollowRequest {
                            HStack {
                                Button("Accept") { Task { await model.respond(notification, accept: true) } }.buttonStyle(.pgPrimary)
                                Button("Decline", role: .destructive) { Task { await model.respond(notification, accept: false) } }
                                    .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                            }
                        }
                    }
                    if notification.isUnread {
                        Circle().fill(accent.color).frame(width: 8, height: 8).accessibilityLabel("Unread")
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture { Task { await model.markRead(notification) } }
            }
        }
        .overlay {
            if model.isLoading { ProgressView() }
            else if model.notifications.isEmpty {
                VStack(spacing: PGSpacing.sm) {
                    Image(systemName: "bell").font(.system(size: 32)).foregroundStyle(PGColor.muted)
                    Text("No notifications").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                }
            }
        }
        .navigationTitle("Notifications")
        .refreshable { await model.refresh() }
        .task(id: app.session?.userId) { if let session = app.session { await model.configure(session) } }
        .alert("Progressa", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }
}

struct ProgressaNotificationSettingsView: View {
    @EnvironmentObject private var app: ProgressaModel
    @StateObject private var model = ProgressaNotificationModel()

    var body: some View {
        PGForm {
            Toggle("New followers and requests", isOn: $model.preferences.newFollowers)
            Toggle("Likes on my posts", isOn: $model.preferences.likes)
            Toggle("Comments and replies", isOn: $model.preferences.comments)
        }
        .navigationTitle("Notification settings")
        .toolbar { Button("Save") { Task { await model.savePreferences() } } }
        .task(id: app.session?.userId) { if let session = app.session { await model.configure(session) } }
    }
}
