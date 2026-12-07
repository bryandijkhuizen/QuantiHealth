import SwiftUI

/// Centralized design tokens shared visually with the Quantivita Desktop web dashboard
/// (see docs/quantivita-desktop-vision.md section 4). Minimal, neutral surfaces with
/// restrained, domain-colored accents — never gradients or decorative chrome.

/// One semantic health domain. Colors match the desktop dashboard exactly in light mode
/// and are brightened for contrast against dark surfaces.
enum QHDomain: CaseIterable {
    case activity, workouts, heart, energy, sleep, recovery, body, nutrition
    /// Not a Health sub-domain like the others — the Training side of the app (see
    /// docs/progressa-integration.md §2.4/§2.8). Added as a QHDomain case rather than a
    /// parallel type so QHMetricCard/QHSectionHeader/etc. work for Training screens as-is.
    case training

    var color: Color {
        switch self {
        case .activity: QHPalette.domain("#70AD8B")
        case .workouts: QHPalette.domain("#608DBB")
        case .heart: QHPalette.domain("#E36C7A")
        case .energy: QHPalette.domain("#E29A4E")
        case .sleep: QHPalette.domain("#9893D5")
        case .recovery: QHPalette.domain("#52AAA5")
        case .body: QHPalette.domain("#8192A6")
        case .nutrition: QHPalette.domain("#B3A16B")
        case .training: QHPalette.domain("#B9542E")
        }
    }

    /// Default SF Symbol for this domain; a view may override with a more specific icon.
    var icon: String {
        switch self {
        case .activity: "figure.walk"
        case .workouts: "figure.run"
        case .heart: "heart.fill"
        case .energy: "flame.fill"
        case .sleep: "moon.fill"
        case .recovery: "battery.75percent"
        case .body: "figure.arms.open"
        case .nutrition: "fork.knife"
        case .training: "dumbbell.fill"
        }
    }
}

/// Which side of the app is showing: Health (the original Quantivita domains above) or
/// Training (Progressa's workouts/routines, unified via the shared database — see
/// docs/progressa-integration.md §0/§2.4). Persisted via @AppStorage on RootView, mirroring
/// the existing accentColor pattern, so the choice survives relaunch.
enum AppEnvironment: String {
    case health, training
}

enum QHPalette {
    /// Exact hex in light mode; lightened for legibility on dark backgrounds.
    static func domain(_ hex: String) -> Color {
        Color(uiColor: UIColor { traits in
            let base = UIColor(qhHex: hex)
            return traits.userInterfaceStyle == .dark ? base.qhBrightened(by: 0.16) : base
        })
    }
}

/// Semantic action/status colors from the Strava-upload & training-logging redesign
/// handoff — distinct from QHDomain (which colors measured health *categories*): these
/// mark what an action *does*, so the mapping is fixed. Orange is always "Strava
/// upload"; indigo is always "Merge" or another primary action. Never swap them.
enum QHAccent {
    static let primary = QHPalette.domain("#3F4FD1")
    static let primaryTint = QHPalette.domain("#EEF0FF")
    static let primaryTextOnTint = QHPalette.domain("#2F3BA8")
    static let strava = QHPalette.domain("#C73B00")
    static let stravaTint = QHPalette.domain("#FFF1EA")
    static let stravaTextOnTint = QHPalette.domain("#9A3412")
    static let success = QHPalette.domain("#1F7A3D")
    static let progressa = QHPalette.domain("#8A2BB0")
    static let progressaTint = QHPalette.domain("#F6ECFA")
}

enum QHSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum QHRadius {
    static let card: CGFloat = 20
    static let control: CGFloat = 14
    static let chip: CGFloat = 10
}

enum QHSurface {
    static var background: Color { Color(uiColor: .systemGroupedBackground) }
    static var card: Color { Color(uiColor: .secondarySystemGroupedBackground) }
    static var border: Color { Color(uiColor: .separator).opacity(0.5) }
}

enum QHAnimation {
    static let standard = Animation.easeOut(duration: 0.22)
}

extension Font {
    /// Large tabular-numeral value text, used for prominent statistics.
    static func qhValue(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default).monospacedDigit()
    }
    static let qhLabel = Font.subheadline.weight(.medium)
    static let qhSectionTitle = Font.title3.weight(.semibold)
}

struct QHCardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(QHSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(QHSurface.card, in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous)
                    .strokeBorder(QHSurface.border, lineWidth: 1)
            }
    }
}

extension View {
    /// Applies the shared neutral card surface: subtle border, minimal shadow-free elevation.
    func qhCard() -> some View { modifier(QHCardStyle()) }
}

private extension UIColor {
    convenience init(qhHex hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var rgb: UInt64 = 0
        Scanner(string: value).scanHexInt64(&rgb)
        let r = CGFloat((rgb & 0xFF0000) >> 16) / 255
        let g = CGFloat((rgb & 0x00FF00) >> 8) / 255
        let b = CGFloat(rgb & 0x0000FF) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }

    func qhBrightened(by amount: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        return UIColor(hue: h, saturation: max(0, s - amount * 0.3), brightness: min(1, b + amount), alpha: a)
    }
}
