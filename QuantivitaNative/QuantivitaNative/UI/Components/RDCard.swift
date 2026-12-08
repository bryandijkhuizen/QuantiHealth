import SwiftUI

struct RDCard<Content: View>: View {
    var padding: CGFloat = RDSpacing.lg
    var background: Color = RDColor.surface
    var cornerRadius: CGFloat = RDRadius.card
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: RDSpacing.md) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct RDSectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(RDFont.captionBold())
                .tracking(0.6)
                .foregroundStyle(RDColor.muted)
            Spacer()
            if let trailing {
                Text(trailing).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
        .padding(.horizontal, RDSpacing.xs)
    }
}

/// A plain list-style card: rows separated by hairlines, no outer padding (rows manage
/// their own), matching the "Needs action" / "Uploaded" lists in SyncCenter.
struct RDListCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .background(RDColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
    }
}

struct RDRowDivider: View {
    var body: some View { Rectangle().fill(RDColor.separator).frame(height: 1) }
}

/// Small non-blocking notice for a feature that's temporarily unavailable (e.g. a backend
/// outage) — used instead of the app-wide alert so it doesn't interrupt whatever else the
/// user is doing elsewhere in the app.
struct RDUnavailableNotice: View {
    let text: String
    var body: some View {
        RDCard {
            HStack(spacing: RDSpacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(RDColor.warningText)
                Text(text).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }
}
