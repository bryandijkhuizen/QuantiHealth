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
                .padding(.horizontal, 6).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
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
            let live: SyncLine.Live = sync.live.map { $0.isLost(now: now) ? .lost(since: $0.receivedAt) : .streaming } ?? .none
            return SyncLine.text(reachable: sync.reachable, lastData: sync.server?.lastData, lastFromPhone: sync.server?.lastFromPhone, live: live, now: now)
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
                Text("New data appears by itself. The route is Apple Watch, iPhone, server, Mac.")
                    .font(QVFont.text(12)).foregroundStyle(QV.muted).fixedSize(horizontal: false, vertical: true)
                QuietButton(title: "Sign out") { state.signOut() }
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
