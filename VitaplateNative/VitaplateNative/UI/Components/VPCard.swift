import SwiftUI

/// A flat card: surface color, 16 pt corners, no shadow and no gradient.
struct VPCard<Content: View>: View {
    var padding: CGFloat = VPSpacing.l
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(VPColor.surface, in: RoundedRectangle(cornerRadius: VPRadius.card, style: .continuous))
    }
}

/// A divider line inside a card.
struct VPLine: View {
    var body: some View {
        Rectangle().fill(VPColor.line).frame(height: 1).accessibilityHidden(true)
    }
}

/// The honey-tinted note used for 'Choose a slower pace'. Calm, never red.
struct VPNotice: View {
    let title: String
    let message: String

    var body: some View {
        (Text(title).font(VPTextStyle.bodyStrong.font).foregroundStyle(VPColor.ink)
            + Text(" ") + Text(message).font(VPTextStyle.body.font).foregroundStyle(VPColor.ink))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(VPSpacing.l)
            .background(VPColor.honeyTint, in: RoundedRectangle(cornerRadius: VPRadius.card, style: .continuous))
    }
}
