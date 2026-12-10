import SwiftUI

/// "Where this workout lives" row: icon + source name + status text (Detail screen).
struct RDLinkStatusRow: View {
    enum Kind { case health, progressa, strava }

    let kind: Kind
    let title: String
    let status: String
    var statusColor: Color? = nil

    var body: some View {
        HStack(spacing: RDSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint)
                Image(systemName: iconName).font(.system(size: 15, weight: .semibold)).foregroundStyle(iconColor)
            }
            .frame(width: 36, height: 36)
            Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Spacer()
            Text(status).font(RDFont.captionBold()).foregroundStyle(statusColor ?? RDColor.success)
        }
    }

    private var tint: Color {
        switch kind { case .health: RDColor.healthTint; case .progressa: RDColor.progressaTint; case .strava: RDColor.stravaTint }
    }
    private var iconColor: Color {
        switch kind { case .health: RDColor.health; case .progressa: RDColor.progressa; case .strava: RDColor.strava }
    }
    private var iconName: String {
        switch kind { case .health: "heart.fill"; case .progressa: "chart.bar.fill"; case .strava: "arrow.up" }
    }
}

/// Compact inline chip: a colored dot (or checkmark) plus label, used in a workout card's
/// status footer ("Not on Strava", "On Strava", "Saved to Apple Health").
struct RDInlineStatusChip: View {
    enum Tone { case strava, success, neutral }

    let text: String
    var tone: Tone = .neutral
    var showMarker: Bool = true
    /// Set to make the chip tappable (e.g. the Apple Health chip opening the Health app)
    /// without changing how it looks.
    var onTap: (() -> Void)? = nil

    var body: some View {
        Group {
            if let onTap {
                Button(action: onTap) { content }
            } else {
                content
            }
        }
    }

    private var content: some View {
        HStack(spacing: 6) {
            if showMarker {
                if tone == .success {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy))
                } else {
                    Circle().fill(color).frame(width: 8, height: 8)
                }
            }
            Text(text)
        }
        .font(RDFont.captionBold())
        .foregroundStyle(color)
    }

    private var color: Color {
        switch tone { case .strava: RDColor.stravaTintText; case .success: RDColor.success; case .neutral: RDColor.muted }
    }
}

/// A workout card's footer row: one or more status chips, plus an optional trailing
/// action (Upload / Merge), as seen on Main, TrainingToday and SyncCenter.
struct RDWorkoutStatusFooter: View {
    let chips: [RDInlineStatusChip]
    var actionTitle: String? = nil
    var actionStyle: RDButton.Style = .strava
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: RDSpacing.sm) {
            HStack(spacing: RDSpacing.md) { ForEach(chips.indices, id: \.self) { chips[$0] } }
            Spacer()
            if let actionTitle, let action {
                RDButton(title: actionTitle, style: actionStyle, size: .small, fillWidth: false, action: action)
            }
        }
    }
}
