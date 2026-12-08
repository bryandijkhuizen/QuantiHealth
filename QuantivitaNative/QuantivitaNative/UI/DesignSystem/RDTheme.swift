import SwiftUI
import UIKit

/// Design tokens for the from-scratch Quantivita redesign (docs/design/DESIGN_HANDOFF.md).
/// Independent of the existing DesignSystem/QH* tokens: nothing here is shared with them.
func rdColor(_ hex: UInt32, opacity: Double = 1) -> Color {
    Color(
        .sRGB,
        red: Double((hex >> 16) & 0xFF) / 255,
        green: Double((hex >> 8) & 0xFF) / 255,
        blue: Double(hex & 0xFF) / 255,
        opacity: opacity
    )
}

/// An adaptive color: `light` in light mode, `dark` in dark mode. Every RDColor token is built
/// from this, not from a fixed `rdColor(_:)` value — a fixed value stays the same hex in both
/// modes, which is how the redesign originally shipped with unreadable (invisible) text: default,
/// unstyled SwiftUI text uses the system's adaptive `.primary`/`.secondary` colors and so turns
/// white under a dark colorScheme, while a fixed-hex RDColor.background/surface stayed locked to
/// its light value — producing white text on a white card. Tying every token to the same
/// light/dark switch keeps text and its background in sync in both modes.
func rdAdaptiveColor(light: UInt32, dark: UInt32, opacity: Double = 1) -> Color {
    Color(UIColor { traits in
        UIColor(rdColor(traits.userInterfaceStyle == .dark ? dark : light, opacity: opacity))
    })
}

private extension Color {
    /// This color's own RGB, blended toward pure white/black by `amount` (0 = unchanged, 1 =
    /// fully white/black) — SwiftUI has no color-mixing API before iOS 18, so RDColor.primary's
    /// light tint/readable-text variants are derived this way from whichever accent the user
    /// picked, instead of needing a hand-picked hex pair per accent color.
    func rdBlended(towardWhite amount: Double) -> Color { rdBlended(toward: (1, 1, 1), amount: amount) }
    func rdBlended(towardBlack amount: Double) -> Color { rdBlended(toward: (0, 0, 0), amount: amount) }
    private func rdBlended(toward target: (Double, Double, Double), amount: Double) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(
            red: Double(r) * (1 - amount) + target.0 * amount,
            green: Double(g) * (1 - amount) + target.1 * amount,
            blue: Double(b) * (1 - amount) + target.2 * amount
        )
    }
}

/// The user's chosen accent (You > Appearance), darkened enough that the white text used on a
/// `.primary`-style filled button stays legible regardless of which of the 6 accent swatches is
/// picked — a few of them (lime, cyan, the brighter orange) are too light on their own for
/// readable white text. The picker itself still shows the true, undarkened swatch; only
/// RDColor's own tokens apply this.
private var rdSelectedAccent: Color {
    QuantivitaAppearance.color(UserDefaults.standard.string(forKey: "accentColor") ?? "violet").rdBlended(towardBlack: 0.22)
}

/// An adaptive color derived from `rdSelectedAccent` rather than a fixed light/dark hex pair —
/// `light`/`dark` transform it into that mode's tint or readable-text variant.
private func rdAdaptiveAccentColor(light: @escaping (Color) -> Color, dark: @escaping (Color) -> Color) -> Color {
    Color(UIColor { traits in
        UIColor(traits.userInterfaceStyle == .dark ? dark(rdSelectedAccent) : light(rdSelectedAccent))
    })
}

enum RDColor {
    static let background = rdAdaptiveColor(light: 0xF2F2F7, dark: 0x000000)
    static let surface = rdAdaptiveColor(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let ink = rdAdaptiveColor(light: 0x15161A, dark: 0xF2F2F7)
    static let muted = rdAdaptiveColor(light: 0x5F6068, dark: 0xA1A1AA)
    static let mutedAlt = rdAdaptiveColor(light: 0x42434A, dark: 0xC7C7CC)
    static let separator = rdAdaptiveColor(light: 0xEEEEF2, dark: 0x2C2C2E)
    static let separatorStrong = rdAdaptiveColor(light: 0xE5E5EA, dark: 0x3A3A3C)
    static let inactiveBorder = rdAdaptiveColor(light: 0xC7C7CC, dark: 0x48484A)
    static let dashedBorder = rdAdaptiveColor(light: 0xB9BEEA, dark: 0x4B4F8C)
    static let destructive = rdAdaptiveColor(light: 0xB42318, dark: 0xFF6961)

    /// Tracks the user's chosen accent (You > Appearance) live, not a fixed indigo — every
    /// screen that calls RDColor.primary re-themes when the user picks a different accent.
    static var primary: Color { rdSelectedAccent }
    static var primaryTint: Color { rdAdaptiveAccentColor(light: { $0.rdBlended(towardWhite: 0.88) }, dark: { $0.rdBlended(towardBlack: 0.72) }) }
    static var primaryTintText: Color { rdAdaptiveAccentColor(light: { $0.rdBlended(towardBlack: 0.35) }, dark: { $0.rdBlended(towardWhite: 0.4) }) }

    static let strava = rdAdaptiveColor(light: 0xC73B00, dark: 0xFF9359)
    static let stravaTint = rdAdaptiveColor(light: 0xFFF1EA, dark: 0x3A2514)
    static let stravaTintText = rdAdaptiveColor(light: 0x9A3412, dark: 0xFFBA93)

    static let success = rdAdaptiveColor(light: 0x1F7A3D, dark: 0x4ADE80)
    static let successTint = rdAdaptiveColor(light: 0xEAF6EE, dark: 0x16301F)

    static let health = rdAdaptiveColor(light: 0xC9455A, dark: 0xFF93A4)
    static let healthTint = rdAdaptiveColor(light: 0xFCEBEE, dark: 0x3A1E22)

    static let training = rdAdaptiveColor(light: 0xA4502F, dark: 0xE6A479)
    static let run = rdAdaptiveColor(light: 0x2E7D74, dark: 0x5CC2B5)
    static let mcp = rdAdaptiveColor(light: 0x6B3FA0, dark: 0xC9A3F0)
    static let mcpTint = rdAdaptiveColor(light: 0xF3ECFA, dark: 0x2E2038)

    static let progressa = rdAdaptiveColor(light: 0x8A2BB0, dark: 0xD79AF0)
    static let progressaTint = rdAdaptiveColor(light: 0xF6ECFA, dark: 0x33203A)

    static let warningTint = rdAdaptiveColor(light: 0xFFF7ED, dark: 0x3A2E1A)
    static let warningText = rdAdaptiveColor(light: 0x7C2D12, dark: 0xFFBE98)

    static let weekDotInactive = rdAdaptiveColor(light: 0xECECF1, dark: 0x2C2C2E)
}

enum RDSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
}

enum RDRadius {
    /// Primary cards.
    static let card: CGFloat = 20
    /// Small rows inside a card stack (e.g. a split-run part).
    static let row: CGFloat = 16
    /// Controls, inputs, stepper pills.
    static let control: CGFloat = 14
    /// Compact chips and secondary pills.
    static let chip: CGFloat = 10
    static let pill: CGFloat = 999
}

/// Primary bottom action buttons: height 52, radius 14 (DESIGN_HANDOFF.md tokens table).
enum RDMetrics {
    static let primaryButtonHeight: CGFloat = 52
    static let secondaryButtonHeight: CGFloat = 48
    static let compactButtonHeight: CGFloat = 44
    static let smallButtonHeight: CGFloat = 36
    static let minTouchTarget: CGFloat = 44
    static let tabBarHeight: CGFloat = 68
}

enum RDFont {
    static func largeTitle() -> Font { .system(size: 34, weight: .heavy) }
    static func title() -> Font { .system(size: 30, weight: .heavy) }
    static func cardTitle() -> Font { .system(size: 20, weight: .bold) }
    static func headline() -> Font { .system(size: 17, weight: .bold) }
    static func bodyBold() -> Font { .system(size: 15, weight: .semibold) }
    static func body() -> Font { .system(size: 15, weight: .regular) }
    static func caption() -> Font { .system(size: 13, weight: .regular) }
    static func captionBold() -> Font { .system(size: 13, weight: .semibold) }
    static func micro() -> Font { .system(size: 11, weight: .bold) }
}

/// -0.02em tracking used on large titles in the mockups.
struct RDTightTracking: ViewModifier {
    func body(content: Content) -> some View { content.tracking(-0.3) }
}

extension View {
    func rdTightTracking() -> some View { modifier(RDTightTracking()) }
}

/// Muscle-group taxonomy used to section the Strava exercise picker and the
/// in-app exercise library (Fase 0 open question: resolved as a keyword heuristic,
/// see StravaExerciseCatalog.swift).
enum RDMuscleGroup: String, CaseIterable, Identifiable {
    case chest, back, shoulders, biceps, triceps, legs, glutes, core, fullBody, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chest: return "Chest"
        case .back: return "Back"
        case .shoulders: return "Shoulders"
        case .biceps: return "Biceps"
        case .triceps: return "Triceps"
        case .legs: return "Legs"
        case .glutes: return "Glutes"
        case .core: return "Core"
        case .fullBody: return "Full body"
        case .other: return "Other"
        }
    }
}
