import SwiftUI

/// PrimaryButton (indigo) and StravaButton (orange) from the Fase 1 component list are two
/// styles of this single button, not separate types — the mockups never vary their shape,
/// only their color and size.
struct RDButton: View {
    enum Style { case primary, strava, tint, outline, dark, neutral }
    enum Size { case large, medium, compact, small }

    var title: String
    var systemImage: String? = nil
    var style: Style = .primary
    var size: Size = .large
    var fillWidth: Bool = true
    var isLoading: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView().tint(foreground)
                } else {
                    if let systemImage { Image(systemName: systemImage) }
                    Text(title)
                }
            }
            .font(font)
            .lineLimit(1)
            .frame(maxWidth: fillWidth ? .infinity : nil)
            // Deliberate deviation from the mockup's 36pt "small" chip height: the handoff's
            // own touch-target rule (min 44pt) wins over the pixel spec. Flagged to the user
            // in the Fase 1 summary.
            .frame(height: max(height, RDMetrics.minTouchTarget))
            .padding(.horizontal, fillWidth ? 0 : 16)
            .foregroundStyle(foreground)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }

    private var height: CGFloat {
        switch size {
        case .large: RDMetrics.primaryButtonHeight
        case .medium: RDMetrics.secondaryButtonHeight
        case .compact: RDMetrics.compactButtonHeight
        case .small: RDMetrics.smallButtonHeight
        }
    }
    private var radius: CGFloat { size == .small ? RDRadius.chip : RDRadius.control }
    private var font: Font {
        switch size {
        case .large: RDFont.headline()
        case .medium: .system(size: 16, weight: .semibold)
        case .compact, .small: RDFont.bodyBold()
        }
    }
    private var background: Color {
        switch style {
        case .primary: RDColor.primary
        case .strava: RDColor.strava
        case .tint: RDColor.primaryTint
        case .outline: RDColor.background
        case .dark: RDColor.ink
        case .neutral: rdAdaptiveColor(light: 0xE4E4EA, dark: 0x2C2C2E)
        }
    }
    private var foreground: Color {
        switch style {
        case .primary, .strava, .dark: .white
        case .tint: RDColor.primaryTintText
        case .outline: RDColor.ink
        case .neutral: RDColor.muted
        }
    }
}

/// Sticky bottom bar: white 97%, top hairline, 14/16 padding (DESIGN_HANDOFF.md).
/// Screens attach it with `.safeAreaInset(edge: .bottom) { RDBottomActionBar { ... } }`.
struct RDBottomActionBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: RDSpacing.sm) { content }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.top, 14)
            .padding(.bottom, RDSpacing.sm)
            .background(RDColor.surface.opacity(0.97))
            .overlay(alignment: .top) { Rectangle().fill(RDColor.separatorStrong).frame(height: 1) }
    }
}
