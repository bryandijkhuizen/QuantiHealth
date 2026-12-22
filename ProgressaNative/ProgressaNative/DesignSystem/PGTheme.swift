import CoreText
import SwiftUI
import UIKit

/// Design tokens for Progressa, following the "Progressa redesign" huisstijl: the same ground,
/// surfaces and type as Quantivita (`RDTheme`), with Progressa purple (or the chosen accent
/// preset) as the brand accent.
func pgColor(_ hex: UInt32, opacity: Double = 1) -> Color {
    Color(
        .sRGB,
        red: Double((hex >> 16) & 0xFF) / 255,
        green: Double((hex >> 8) & 0xFF) / 255,
        blue: Double(hex & 0xFF) / 255,
        opacity: opacity
    )
}

func pgAdaptiveColor(light: UInt32, dark: UInt32, opacity: Double = 1) -> Color {
    pgAdaptiveColor(light: light, lightOpacity: opacity, dark: dark, darkOpacity: opacity)
}

func pgAdaptiveColor(light: UInt32, lightOpacity: Double, dark: UInt32, darkOpacity: Double) -> Color {
    Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(pgColor(dark, opacity: darkOpacity))
            : UIColor(pgColor(light, opacity: lightOpacity))
    })
}

enum PGColor {
    /// `ground`: page background.
    static let background = pgAdaptiveColor(light: 0xE6E9E0, dark: 0x0B0F14)
    /// `surface`: cards, list rows.
    static let surface = pgAdaptiveColor(light: 0xF4F5F0, dark: 0x121821)
    /// `surface-raised`: secondary buttons, inputs, round icon buttons, chips.
    static let surfaceRaised = pgAdaptiveColor(light: 0xD9DDD1, dark: 0x1A222D)
    static let line = pgAdaptiveColor(light: 0x0B0F14, lightOpacity: 0.14, dark: 0xFFFFFF, darkOpacity: 0.10)
    static let ink = pgAdaptiveColor(light: 0x0B0F14, dark: 0xF4F6F8)
    static let muted = pgAdaptiveColor(light: 0x4B5563, dark: 0xA9B3C1)
    /// Text and icons on an accent fill.
    static let onAccent = pgColor(0x0B0F14)
    static let danger = pgAdaptiveColor(light: 0xB42318, dark: 0xFF9C9C)
    static let dangerTint = pgColor(0xFF9C9C, opacity: 0.14)
    static let success = pgAdaptiveColor(light: 0x166534, dark: 0x5EE08A)
    /// Heart rate and Apple Health.
    static let heart = pgAdaptiveColor(light: 0xB91C1C, dark: 0xFF8A8A)
    /// Warm-up sets and other cautions.
    static let warning = pgAdaptiveColor(light: 0xA0480C, dark: 0xFFB27A)
    static let mapRoad = pgAdaptiveColor(light: 0xC3C9B9, dark: 0x2A3442)
}

enum PGSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
}

enum PGRadius {
    static let card: CGFloat = 16
    static let control: CGFloat = 12
    static let chip: CGFloat = 8
    static let pill: CGFloat = 999
}

enum PGMetrics {
    static let primaryButtonHeight: CGFloat = 52
    static let secondaryButtonHeight: CGFloat = 44
    static let minTouchTarget: CGFloat = 44
    static let tabBarHeight: CGFloat = 68
    /// Room the floating tab bar takes at the bottom of every tab.
    static let tabBarInset: CGFloat = 76
}

/// Space Grotesk for titles and large numbers, the system font for text. Numbers are tabular.
enum PGFont {
    static func largeTitle() -> Font { display(40) }
    static func title() -> Font { display(28) }
    static func cardTitle() -> Font { display(20) }
    static func headline() -> Font { text(16, .semibold) }
    static func body() -> Font { text(16) }
    static func caption() -> Font { text(14) }
    static func captionBold() -> Font { text(14, .semibold) }
    static func micro() -> Font { text(12, .semibold) }

    static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        PGDisplayFont.font(size: size, weight: weight) ?? .system(size: size, weight: weight).monospacedDigit()
    }

    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

/// Space Grotesk (SIL OFL 1.1, asset "SpaceGrotesk", license in "SpaceGroteskLicense"), a
/// variable font registered from a file in Caches, the same way Quantivita does it.
enum PGDisplayFont {
    static let isRegistered: Bool = {
        guard let data = NSDataAsset(name: "SpaceGrotesk")?.data,
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return false }
        let url = caches.appendingPathComponent("SpaceGrotesk-\(data.count).ttf")
        if !FileManager.default.fileExists(atPath: url.path) {
            guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return true
    }()

    static func font(size: CGFloat, weight: Font.Weight) -> Font? {
        ctFont(size: size, weight: weight).map { Font($0).monospacedDigit() }
    }

    static func uiFont(size: CGFloat, weight: Font.Weight) -> UIFont {
        guard isRegistered else { return .systemFont(ofSize: size, weight: .semibold) }
        let wghtAxis = NSNumber(value: 0x7767_6874) // 'wght'
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: "Space Grotesk",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wghtAxis: wght(weight)],
        ])
        let font = UIFont(descriptor: descriptor, size: size)
        return font.familyName == "Space Grotesk" ? font : .systemFont(ofSize: size, weight: .semibold)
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

// MARK: Accent

private struct PGAccentKey: EnvironmentKey {
    static let defaultValue = ProgressaAccent.presets[0]
}

extension EnvironmentValues {
    /// The accent preset the user chose in Appearance.
    var pgAccent: ProgressaAccent {
        get { self[PGAccentKey.self] }
        set { self[PGAccentKey.self] = newValue }
    }
}

// MARK: Floating tab bar

private struct PGTabBarInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Room the floating `PGTabBar` takes at the bottom of a tab; 0 outside the tab shell.
    /// Read by `pgScreen()` and by bottom bars so content stays above the pill.
    var pgTabBarInset: CGFloat {
        get { self[PGTabBarInsetKey.self] }
        set { self[PGTabBarInsetKey.self] = newValue }
    }
}

// MARK: UIKit chrome

enum PGAppearance {
    /// Navigation bars on the ground color with Space Grotesk titles; segmented pickers in the
    /// raised surface. Called once at launch and again when the accent changes.
    static func apply(accent: ProgressaAccent) {
        let ink = UIColor(PGColor.ink)
        // Only the title fonts: the bar keeps the system background (glass on iOS 26). An opaque
        // custom background hid the large title there.
        let bar = UINavigationBarAppearance()
        bar.configureWithDefaultBackground()
        bar.largeTitleTextAttributes = [.font: PGDisplayFont.uiFont(size: 40, weight: .semibold), .foregroundColor: ink]
        bar.titleTextAttributes = [.font: PGDisplayFont.uiFont(size: 18, weight: .semibold), .foregroundColor: ink]
        let navigation = UINavigationBar.appearance()
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.largeTitleTextAttributes = bar.largeTitleTextAttributes
        edge.titleTextAttributes = bar.titleTextAttributes
        navigation.standardAppearance = bar
        navigation.scrollEdgeAppearance = edge
        navigation.compactAppearance = bar

        let segmented = UISegmentedControl.appearance()
        segmented.backgroundColor = UIColor(PGColor.surface)
        segmented.selectedSegmentTintColor = UIColor(PGColor.surfaceRaised)
        segmented.setTitleTextAttributes([.foregroundColor: UIColor(PGColor.muted), .font: UIFont.systemFont(ofSize: 14, weight: .semibold)], for: .normal)
        segmented.setTitleTextAttributes([.foregroundColor: ink, .font: UIFont.systemFont(ofSize: 14, weight: .semibold)], for: .selected)

        UIRefreshControl.appearance().tintColor = UIColor(PGColor.muted)
        UITextField.appearance().tintColor = UIColor(accent.text)
    }
}
