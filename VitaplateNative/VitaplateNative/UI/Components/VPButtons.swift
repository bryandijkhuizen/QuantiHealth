import SwiftUI

/// The one main action of a screen: honey with dark text.
struct VPPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .vpText(.bodyStrong, color: VPColor.onHoney)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VPSpacing.m)
            .frame(maxWidth: .infinity, minHeight: VPSize.buttonHeight)
            .background(VPColor.honey, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
    }
}

/// A second action next to or below the main one.
struct VPSecondaryButtonStyle: ButtonStyle {
    var fillsWidth = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .vpText(.bodyStrong)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VPSpacing.l)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: VPSize.buttonHeight)
            .background(VPColor.surfaceRaised, in: RoundedRectangle(cornerRadius: VPRadius.button, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

/// A quiet action without a fill, such as 'Log without a plan'.
struct VPQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .vpText(.bodyStrong)
            .frame(maxWidth: .infinity, minHeight: VPSize.touchMin)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == VPPrimaryButtonStyle {
    static var vpPrimary: VPPrimaryButtonStyle { VPPrimaryButtonStyle() }
}

extension ButtonStyle where Self == VPSecondaryButtonStyle {
    static var vpSecondary: VPSecondaryButtonStyle { VPSecondaryButtonStyle() }
    /// As wide as its text, for buttons inside a row.
    static var vpSecondaryCompact: VPSecondaryButtonStyle { VPSecondaryButtonStyle(fillsWidth: false) }
}

extension ButtonStyle where Self == VPQuietButtonStyle {
    static var vpQuiet: VPQuietButtonStyle { VPQuietButtonStyle() }
}

/// A round button with one SF Symbol: the + on a meal, − and + next to a number, back and forward.
struct VPIconButton: View {
    enum Kind { case raised, honey }

    let systemImage: String
    let label: String
    var kind: Kind = .raised
    var diameter: CGFloat = VPSize.touchMin
    /// Color of the symbol on a raised button. Ink when not set.
    var tint: Color? = nil
    /// Keeps counting while held down.
    var repeats = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: diameter * 0.4, weight: .medium))
                .foregroundStyle(kind == .honey ? VPColor.onHoney : (tint ?? VPColor.ink))
                .frame(width: diameter, height: diameter)
                .background(kind == .honey ? VPColor.honey : VPColor.surfaceRaised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(repeats ? .enabled : .disabled)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}
