import CoreText
import SwiftUI
import UIKit

/// Design tokens for Quantivita, following the huisstijl in docs/design/huisstijl/tokens.json
/// (restyled screens: docs/design/**/screens, `*-licht` for the light theme).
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
/// from this, not from a fixed `rdColor(_:)` value, so text and its background always switch
/// together (a fixed value once left white text on a white card in dark mode).
func rdAdaptiveColor(light: UInt32, dark: UInt32, opacity: Double = 1) -> Color {
    rdAdaptiveColor(light: light, lightOpacity: opacity, dark: dark, darkOpacity: opacity)
}

func rdAdaptiveColor(light: UInt32, lightOpacity: Double, dark: UInt32, darkOpacity: Double) -> Color {
    Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(rdColor(dark, opacity: darkOpacity))
            : UIColor(rdColor(light, opacity: lightOpacity))
    })
}

/// Dark and light themes with one brand accent (mint). Older token names stay as aliases so
/// every screen picks up the huisstijl without per-screen color edits; the aliases follow how
/// the restyled screens in docs/design recolored each old value.
enum RDColor {
    // MARK: Huisstijl tokens
    /// `ground`: page background.
    static let background = rdAdaptiveColor(light: 0xE6E9E0, dark: 0x0B0F14)
    /// `surface`: cards and panels.
    static let surface = rdAdaptiveColor(light: 0xF4F5F0, dark: 0x121821)
    /// `surface-raised`: secondary buttons, inputs, the selected segment.
    static let surfaceRaised = rdAdaptiveColor(light: 0xD9DDD1, dark: 0x1A222D)
    /// `hud-panel`: bars floating over content (sticky bottom bar, tab bar).
    static let hudPanel = rdAdaptiveColor(light: 0xF4F5F0, lightOpacity: 0.90, dark: 0x0B0F14, darkOpacity: 0.84)
    /// `line`: card borders and dividers.
    static let line = rdAdaptiveColor(light: 0x0B0F14, lightOpacity: 0.14, dark: 0xFFFFFF, darkOpacity: 0.10)
    static let ink = rdAdaptiveColor(light: 0x0B0F14, dark: 0xF4F6F8)
    /// `ink-muted`: labels, units, captions.
    static let muted = rdAdaptiveColor(light: 0x4B5563, dark: 0xA9B3C1)

    /// `mint`: the brand accent as a fill (primary button, selection, chart marks).
    static let primary = rdColor(0x4FE3C1)
    /// `on-mint`: text and icons on a mint fill.
    static let onPrimary = rdColor(0x0B0F14)
    /// `mint-text`: mint as text or icon; the darker variant on light for contrast.
    static let primaryText = rdAdaptiveColor(light: 0x0D6B64, dark: 0x4FE3C1)
    static let primaryTint = rdColor(0x4FE3C1, opacity: 0.14)
    static let primaryTintText = primaryText
    /// Mint at 40%: dashed borders and soft emphasis.
    static let primarySoft = rdColor(0x4FE3C1, opacity: 0.4)

    /// `sky`: rest, recovery, information and connected services.
    static let sky = rdAdaptiveColor(light: 0x0369A1, dark: 0x5EC8FF)
    static let skyTint = rdColor(0x5EC8FF, opacity: 0.14)
    /// `summit`: effort and warnings as text; `summit-fill` as a surface.
    static let summit = rdAdaptiveColor(light: 0xA0480C, dark: 0xFFB27A)
    static let summitFill = rdColor(0xFF8A3D)
    static let summitTint = rdColor(0xFFB27A, opacity: 0.14)
    /// `heart`: heart rate and Apple Health.
    static let heart = rdAdaptiveColor(light: 0xB91C1C, dark: 0xFF8A8A)
    static let heartTint = rdColor(0xFF8A8A, opacity: 0.14)
    static let success = rdAdaptiveColor(light: 0x166534, dark: 0x5EE08A)
    static let successTint = rdColor(0x5EE08A, opacity: 0.14)
    /// `danger`.
    static let destructive = rdAdaptiveColor(light: 0xB42318, dark: 0xFF9C9C)

    // MARK: Aliases kept for existing screens
    static let mutedAlt = ink
    static let separator = line
    static let separatorStrong = line
    static let inactiveBorder = line
    static let dashedBorder = primarySoft
    static let weekDotInactive = surfaceRaised

    /// Strava's own orange, only for Strava marks; upload actions use `primary`.
    static let strava = rdAdaptiveColor(light: 0xC2410C, dark: 0xFC4C02)
    static let stravaTint = summitTint
    static let stravaTintText = summit

    static let health = heart
    static let healthTint = heartTint
    static let healthDark = heart
    static let sleepTint = primaryTint

    /// Training mode has no color of its own any more: its pill is a neutral raised segment.
    static let training = ink
    static let run = primaryText
    static let mcp = sky
    static let mcpTint = skyTint
    static let progressa = sky
    static let progressaTint = skyTint

    static let mind = primaryText
    static let mindTint = primaryTint
    /// The Mind session screen stays dark in both themes.
    static let mindSessionBackground = rdColor(0x0B0F14)
    static let mindSessionInk = rdColor(0xF4F6F8)
    static let mindSessionMuted = rdColor(0xA9B3C1)

    static let warningTint = summitTint
    static let warningText = summit
}

/// 4 pt grid (`space-1` … `space-8`).
enum RDSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
}

enum RDRadius {
    /// `radius-lg`: cards.
    static let card: CGFloat = 16
    /// Rows inside a card stack (e.g. a split-run part).
    static let row: CGFloat = 12
    /// `radius-md`: buttons, inputs, stepper pills.
    static let control: CGFloat = 12
    /// `radius-sm`: tags, chips, small badges.
    static let chip: CGFloat = 8
    /// `radius-xl`: dialogs and sheets.
    static let sheet: CGFloat = 24
    static let pill: CGFloat = 999
}

/// Primary bottom action buttons: height 52, radius 12.
enum RDMetrics {
    static let primaryButtonHeight: CGFloat = 52
    static let secondaryButtonHeight: CGFloat = 48
    static let compactButtonHeight: CGFloat = 44
    static let smallButtonHeight: CGFloat = 36
    static let minTouchTarget: CGFloat = 44
    static let tabBarHeight: CGFloat = 68
}

/// Huisstijl type: Space Grotesk for titles and large numbers (`display`), the system font for
/// text. Numbers are always tabular.
enum RDFont {
    /// `h1`: screen title.
    static func largeTitle() -> Font { display(40) }
    /// `h2`: section title.
    static func title() -> Font { display(28) }
    /// `h3`: card title.
    static func cardTitle() -> Font { display(20) }
    static func headline() -> Font { text(16, .semibold) }
    static func bodyBold() -> Font { text(16, .semibold) }
    /// `body`.
    static func body() -> Font { text(16) }
    /// `body-sm`.
    static func caption() -> Font { text(14) }
    static func captionBold() -> Font { text(14, .semibold) }
    /// `label` (callers uppercase it) / `caption`.
    static func micro() -> Font { text(12, .semibold) }

    /// Space Grotesk at `size`; `.semibold` (600) unless asked otherwise.
    static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        RDDisplayFont.font(size: size, weight: weight) ?? .system(size: size, weight: weight).monospacedDigit()
    }

    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }

    /// A size and weight from before the huisstijl, moved onto its scale the way the restyled
    /// screens did: 13 → 14, 15/17 → 16, 22 → 20, 24–30 → 28, 34 → 40; bold and heavier →
    /// semibold, medium → regular; 20 pt and up in Space Grotesk.
    static func sized(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let mapped = scaled(size)
        return mapped >= 20 ? display(mapped) : text(mapped, textWeight(weight))
    }

    static func scaled(_ size: CGFloat) -> CGFloat {
        switch size {
        case ..<10.5: size
        case ..<12.5: 12
        case ..<14.5: 14
        case ..<17.5: 16
        case ..<19.5: 18
        case ..<23: 20
        case ..<32: 28
        case ..<38: 40
        default: size
        }
    }

    static func textWeight(_ weight: Font.Weight) -> Font.Weight {
        switch weight {
        case .bold, .heavy, .black: .semibold
        case .medium: .regular
        default: weight
        }
    }
}

/// Space Grotesk (SIL OFL 1.1, asset "SpaceGrotesk", license in "SpaceGroteskLicense") is a
/// variable font; each weight is an instance on its `wght` axis. It is registered from a file,
/// not from memory: SwiftUI looks fonts up again by URL, and a font without one crashes there.
enum RDDisplayFont {
    static let isRegistered: Bool = {
        // Never in an app extension: WidgetKit draws widget views in another process, which
        // cannot open a font file in this extension's sandbox, and the widget then stays black
        // on a real device (the simulator has no sandbox). Widgets use the system font.
        guard !Bundle.main.bundlePath.hasSuffix(".appex") else { return false }
        guard let data = NSDataAsset(name: "SpaceGrotesk")?.data,
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return false }
        let url = caches.appendingPathComponent("SpaceGrotesk-\(data.count).ttf")
        if !FileManager.default.fileExists(atPath: url.path) {
            guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        }
        // A second registration fails harmlessly; ctFont(size:weight:) checks the family resolves.
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return true
    }()

    static func font(size: CGFloat, weight: Font.Weight) -> Font? {
        ctFont(size: size, weight: weight).map { Font($0).monospacedDigit() }
    }

    static func ctFont(size: CGFloat, weight: Font.Weight) -> CTFont? {
        guard isRegistered else { return nil }
        let wghtAxis = NSNumber(value: 0x7767_6874) // 'wght'
        let attributes = [
            kCTFontFamilyNameAttribute: "Space Grotesk",
            kCTFontVariationAttribute: [wghtAxis: wght(weight)],
        ] as [CFString: Any] as CFDictionary
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes), size, nil)
        return (CTFontCopyFamilyName(font) as String) == "Space Grotesk" ? font : nil
    }

    static func wght(_ weight: Font.Weight) -> CGFloat {
        switch weight {
        case .ultraLight, .thin, .light: 300
        case .regular: 400
        case .medium: 500
        case .bold, .heavy, .black: 700
        default: 600
        }
    }
}

/// -0.02em tracking on large titles.
struct RDTightTracking: ViewModifier {
    func body(content: Content) -> some View { content.tracking(-0.8) }
}

extension View {
    func rdTightTracking() -> some View { modifier(RDTightTracking()) }
}
