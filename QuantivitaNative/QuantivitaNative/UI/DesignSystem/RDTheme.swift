import SwiftUI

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

enum RDColor {
    static let background = rdColor(0xF2F2F7)
    static let surface = Color.white
    static let ink = rdColor(0x15161A)
    static let muted = rdColor(0x5F6068)
    static let mutedAlt = rdColor(0x42434A)
    static let separator = rdColor(0xEEEEF2)
    static let separatorStrong = rdColor(0xE5E5EA)
    static let inactiveBorder = rdColor(0xC7C7CC)
    static let dashedBorder = rdColor(0xB9BEEA)
    static let destructive = rdColor(0xB42318)

    static let primary = rdColor(0x3F4FD1)
    static let primaryTint = rdColor(0xEEF0FF)
    static let primaryTintText = rdColor(0x2F3BA8)

    static let strava = rdColor(0xC73B00)
    static let stravaTint = rdColor(0xFFF1EA)
    static let stravaTintText = rdColor(0x9A3412)

    static let success = rdColor(0x1F7A3D)

    static let health = rdColor(0xC9455A)
    static let healthTint = rdColor(0xFCEBEE)

    static let training = rdColor(0xA4502F)

    static let progressa = rdColor(0x8A2BB0)
    static let progressaTint = rdColor(0xF6ECFA)

    static let warningTint = rdColor(0xFFF7ED)
    static let warningText = rdColor(0x7C2D12)

    static let weekDotInactive = rdColor(0xECECF1)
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
