import SwiftUI
import UIKit

struct ProgressaNotificationsView: View {
    @EnvironmentObject private var model: ProgressaNotificationModel
    @Environment(\.openSocial) private var openSocial

    var body: some View {
        PGList {
            PushPermissionSection()
            ForEach(model.notifications) { notification in
                NotificationRow(notification: notification)
                    .onAppear { Task { await model.loadMore(after: notification) } }
            }
            if model.hasMore { SocialLoadingRow() }
        }
        .overlay {
            if model.notifications.isEmpty {
                if model.isLoading { ProgressView() }
                else { SocialEmptyState(systemImage: "bell", title: "No notifications", message: "Likes, comments and new followers show up here.") }
            }
        }
        .navigationTitle("Notifications").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Mark all as read", systemImage: "checkmark.circle") { Task { await model.markRead(nil) } }.disabled(model.status.unread == 0)
                Button("Notification settings", systemImage: "slider.horizontal.3") { openSocial(.notificationSettings) }
            } label: { Image(systemName: "ellipsis").accessibilityLabel("Notification options") }
        }
        .refreshable { await model.refresh() }
        .task { await model.refresh() }
    }
}

private struct NotificationRow: View {
    let notification: ProgressaNotification
    @EnvironmentObject private var app: ProgressaModel
    @EnvironmentObject private var model: ProgressaNotificationModel
    @Environment(\.openSocial) private var openSocial
    @Environment(\.pgAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.sm) {
            Button {
                if notification.isUnread { Task { await model.markRead([notification.id]) } }
                if let route = notification.route { openSocial(route) }
            } label: {
                HStack(alignment: .top, spacing: PGSpacing.md) {
                    if let name = notification.actorName {
                        ProgressaAvatarView(path: notification.actorAvatarPath, fallback: name, session: app.session)
                    } else {
                        Image(systemName: notification.type == "moderation_report" ? "flag" : "bell").foregroundStyle(accent.text)
                            .frame(width: 42, height: 42).background(PGColor.surfaceRaised, in: Circle())
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if let name = notification.actorName { Text(name).font(PGFont.headline()).foregroundStyle(PGColor.ink) }
                        Text(notification.message).font(PGFont.body()).foregroundStyle(notification.actorName == nil ? PGColor.ink : PGColor.muted)
                        if let preview = notification.preview { Text(preview).font(PGFont.caption()).foregroundStyle(PGColor.ink).lineLimit(2) }
                        Text(notification.createdAt.formatted(date: .abbreviated, time: .shortened)).font(PGFont.micro()).foregroundStyle(PGColor.muted)
                    }
                    Spacer(minLength: 0)
                    if notification.isUnread { Circle().fill(accent.color).frame(width: 8, height: 8).padding(.top, 6).accessibilityLabel("Unread") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine)
            if notification.isFollowRequest {
                HStack(spacing: PGSpacing.sm) {
                    Button("Accept") { Task { await model.respond(notification, accept: true) } }.buttonStyle(.pgPrimary)
                    Button("Decline") { Task { await model.respond(notification, accept: false) } }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Asks for permission where it makes sense, not when the app starts.
private struct PushPermissionSection: View {
    @ObservedObject private var push = PushNotifications.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch push.permission {
        case .notDetermined:
            Section {
                PGNavRow(title: "Turn on notifications", subtitle: "Know when friends react, also when Progressa is closed", systemImage: "bell.badge")
                Button("Turn on") { Task { await push.requestPermission() } }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
            }
        case .denied:
            Section {
                PGNavRow(title: "Notifications are off", subtitle: "Allow them for Progressa in iPhone Settings", systemImage: "bell.slash")
                Button("Open Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
                    .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
            }
        default: EmptyView()
        }
    }
}

struct ProgressaNotificationSettingsView: View {
    @EnvironmentObject private var model: ProgressaNotificationModel

    var body: some View {
        PGForm {
            PushPermissionSection()
            Section {
                toggle("Likes", \.likes)
                toggle("Comments on my posts", \.comments)
                toggle("Replies to my comments", \.replies)
                toggle("Mentions", \.mentions)
            } header: { Text("Posts").pgHeader() }
            Section {
                toggle("New followers", \.newFollowers)
                toggle("Follow requests and accepts", \.followRequests)
            } header: { Text("Friends").pgHeader() } footer: {
                Text("This is about messages on your phone. The list in the app always shows everything.").foregroundStyle(PGColor.muted)
            }
        }
        .navigationTitle("Notification settings").navigationBarTitleDisplayMode(.inline)
        .task { await model.loadPreferences() }
    }

    private func toggle(_ title: String, _ key: WritableKeyPath<ProgressaNotificationPreferences, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { model.preferences[keyPath: key] }, set: { value in Task { await model.set(key, value) } }))
            .disabled(!model.preferencesLoaded)
    }
}
