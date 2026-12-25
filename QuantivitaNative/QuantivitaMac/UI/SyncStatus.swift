import SwiftUI

/// The line at the bottom of the sidebar. A click shows when each source last brought data in.
struct SyncStatusButton: View {
    @Environment(AppState.self) private var state
    @State private var hover = false

    var body: some View {
        // The text counts in minutes, so it is drawn again every half minute.
        @Bindable var state = state
        return TimelineView(.periodic(from: .now, by: state.live == nil ? 30 : 5)) { timeline in
            let (text, tone) = line(now: timeline.date)
            Button { state.showSources.toggle() } label: {
                HStack(alignment: .top, spacing: 7) {
                    Circle().fill(color(tone)).frame(width: 8, height: 8).padding(.top, 5)
                    Text(text).font(QVFont.text(13)).foregroundStyle(hover ? QV.ink : QV.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 6).padding(.trailing, state.sync == nil ? 6 : 30).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .overlay(alignment: .topTrailing) { if let sync = state.sync { SyncNowButton(sync: sync).padding(.top, 6) } }
            .overlay(alignment: .top) { Rectangle().fill(QV.line).frame(height: 1) }
            .popover(isPresented: $state.showSources, arrowEdge: .trailing) { SourcesPopover(now: timeline.date) }
            .accessibilityLabel("Sync status: \(text)")
            .accessibilityHint("Shows when each source last sent data")
        }
    }

    private func line(now: Date) -> (String, SyncLine.Tone) {
        switch state.mode {
        case .sample, .signedOut:
            return ("Sample data, not synced", .quiet)
        case .server:
            guard let sync = state.sync else { return ("Not connected", .warning) }
            if sync.loading { return ("Connecting", .quiet) }
            if sync.syncing { return ("Syncing", .quiet) }
            let live: SyncLine.Live = sync.live.map { $0.isLost(now: now) ? .lost(since: $0.receivedAt) : .streaming } ?? .none
            return SyncLine.text(reachable: sync.reachable, lastData: sync.server?.lastData, lastFromPhone: sync.server?.lastFromPhone, lastChecked: sync.lastChecked, live: live, now: now)
        }
    }

    private func color(_ tone: SyncLine.Tone) -> Color {
        switch tone {
        case .fresh: QV.ok
        case .quiet: QV.muted
        case .warning: QV.warn
        }
    }
}

/// Asks the server for everything now. It turns while the answer is on its way.
private struct SyncNowButton: View {
    var sync: SyncEngine
    @State private var hover = false

    var body: some View {
        Button { Task { await sync.syncNow() } } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hover ? QV.ink : QV.muted)
                .symbolEffect(.rotate, isActive: sync.syncing)
                .frame(width: 26, height: 26)
                .background(hover ? QV.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sync.syncing)
        .onHover { hover = $0 }
        .help("Sync now")
        .accessibilityLabel(sync.syncing ? "Syncing" : "Sync now")
    }
}

private struct SourcesPopover: View {
    @Environment(AppState.self) private var state
    var now: Date

    var body: some View {
        let sources = state.dashboard?.sources ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text("Sources").font(QVFont.head(16)).foregroundStyle(QV.ink)
            if state.mode == .sample {
                Text("This is invented sample data. Nothing is synced.").font(QVFont.text(13)).foregroundStyle(QV.muted)
                QuietButton(title: "Leave sample data") { state.leaveSample() }
            } else {
                if sources.isEmpty {
                    Text("Nothing received yet.").font(QVFont.text(13)).foregroundStyle(QV.muted)
                }
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(source.name).font(QVFont.text(14, .medium)).foregroundStyle(QV.ink)
                            Spacer(minLength: 24)
                            Text(time(source)).font(QVFont.text(13)).foregroundStyle(source.connected && source.lastReceived != nil ? QV.ink : QV.muted)
                        }
                        if let note = source.note, source.lastReceived != nil {
                            Text(note).font(QVFont.text(12)).foregroundStyle(QV.muted)
                        }
                    }
                }
                Text("New data appears by itself, and the server is checked every 5 minutes. The route is Apple Watch, iPhone, server, Mac."
                     + (state.sync?.lastChecked.map { " Last checked \(SyncLine.ago($0, now: now))." } ?? ""))
                    .font(QVFont.text(12)).foregroundStyle(QV.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let sync = state.sync {
                        QuietButton(title: sync.syncing ? "Syncing" : "Sync now") { Task { await sync.syncNow() } }.disabled(sync.syncing)
                    }
                    QuietButton(title: "Sign out") { state.signOut() }
                }
            }
        }
        .padding(18)
        .frame(width: 320, alignment: .leading)
        .background(QV.card)
    }

    private func time(_ source: Dashboard.SourceStatus) -> String {
        guard source.connected else { return "Not connected" }
        guard let date = source.lastReceived else { return "Nothing received yet" }
        return "\(SyncLine.ago(date, now: now)) · \(SyncLine.clock(date, now: now))"
    }
}
