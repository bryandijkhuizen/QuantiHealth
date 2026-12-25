import AppKit
import CoreText
import SwiftUI

extension Color {
    /// A colour with a dark and a light value. Dark is the default look of the app.
    init(dark: UInt32, light: UInt32, darkAlpha: Double = 1, lightAlpha: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

/// Colours and sizes from the design prototype (docs/design/mac-dashboard/prototype/index.html).
enum QV {
    static let bg = Color(dark: 0x0B0F14, light: 0xF6F7F2)
    static let card = Color(dark: 0x121821, light: 0xFFFFFF)
    static let raised = Color(dark: 0x1A222D, light: 0xEBEEE3)
    static let control = Color(dark: 0x2A3543, light: 0xD3D9C8)
    static let line = Color(dark: 0xFFFFFF, light: 0x0B0F14, darkAlpha: 0.10, lightAlpha: 0.12)
    static let grid = Color(dark: 0xFFFFFF, light: 0x0B0F14, darkAlpha: 0.07, lightAlpha: 0.08)
    static let axis = Color(dark: 0xFFFFFF, light: 0x0B0F14, darkAlpha: 0.22, lightAlpha: 0.30)
    static let ink = Color(dark: 0xF4F6F8, light: 0x0B0F14)
    static let muted = Color(dark: 0xA9B3C1, light: 0x4B5563)
    /// Mint as text or icon: links and the active navigation item. Not a sport colour.
    static let mint = Color(dark: 0x4FE3C1, light: 0x0F766E)
    /// Mint as a fill, with `onMint` text on it.
    static let mintFill = Color(dark: 0x4FE3C1, light: 0x4FE3C1)
    static let onMint = Color(dark: 0x0B0F14, light: 0x0B0F14)
    static let warn = Color(dark: 0xFFB27A, light: 0xA0480C)
    /// Heart rate, and nothing else.
    static let heart = Color(dark: 0xFF8A8A, light: 0xB91C1C)
    static let info = Color(dark: 0x5EC8FF, light: 0x0369A1)
    static let ok = Color(dark: 0x5EE08A, light: 0x166534)

    static let cardRadius: CGFloat = 16
    static let cardPadding: CGFloat = 20
    static let gap: CGFloat = 24
    static let pageMargin: CGFloat = 32
    static let sidebarWidth: CGFloat = 220
}

extension Sport {
    var color: Color {
        switch self {
        case .running: Color(dark: 0xA99BFF, light: 0x6D4FE0)
        case .cycling: Color(dark: 0x7FA32B, light: 0x3A5F0B)
        case .strength: Color(dark: 0xFFC857, light: 0xB7791F)
        case .skating: Color(dark: 0xC93FB0, light: 0xB0189A)
        case .swimming: Color(dark: 0x5BC0EB, light: 0x0B6E99)
        }
    }

    var symbol: String {
        switch self {
        case .running: "figure.run"
        case .cycling: "figure.outdoor.cycle"
        case .strength: "dumbbell"
        case .skating: "figure.ice.skating"
        case .swimming: "figure.pool.swim"
        }
    }

    /// The second way, next to colour, to tell sports apart in stacked charts.
    var pattern: BarPattern {
        switch self {
        case .running: .solid
        case .cycling: .diagonal
        case .strength: .dots
        case .skating: .horizontal
        case .swimming: .vertical
        }
    }
}

/// Space Grotesk 600 for titles and numbers, Inter for other text. Both ship with the app.
enum QVFont {
    static let registered: Bool = {
        for ext in ["ttf", "otf"] {
            for url in Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? [] {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        return true
    }()

    /// Titles and numbers, with digits of equal width.
    static func head(_ size: CGFloat) -> Font {
        _ = registered
        let weightAxis = NSNumber(value: 0x7767_6874) // 'wght'
        let attributes = [
            kCTFontFamilyNameAttribute: "Space Grotesk",
            kCTFontVariationAttribute: [weightAxis: 600],
        ] as [CFString: Any] as CFDictionary
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes), size, nil)
        guard (CTFontCopyFamilyName(font) as String) == "Space Grotesk" else {
            return .system(size: size, weight: .semibold).monospacedDigit()
        }
        return Font(font).monospacedDigit()
    }

    static func text(_ size: CGFloat = 14, _ weight: Font.Weight = .regular) -> Font {
        _ = registered
        let name = weight == .semibold || weight == .bold ? "Inter-SemiBold" : weight == .medium ? "Inter-Medium" : "Inter-Regular"
        return Font.custom(name, fixedSize: size).monospacedDigit()
    }

    /// Small uppercase label above a number.
    static let label = text(12, .medium)
}

extension View {
    /// A card: the surface every block of a page sits on.
    func card(padding: CGFloat = QV.cardPadding) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(QV.card, in: RoundedRectangle(cornerRadius: QV.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: QV.cardRadius).strokeBorder(QV.line, lineWidth: 1))
    }

    /// Uppercase label style: "DISTANCE".
    func labelStyle() -> some View {
        self.font(QVFont.label).tracking(0.6).textCase(.uppercase).foregroundStyle(QV.muted)
    }
}

/// Marker shapes, so that kinds of workout differ by more than colour.
enum MarkKind {
    case dot, square, triangle, diamond, cross
}

struct MarkShape: Shape {
    var kind: MarkKind

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = min(rect.width, rect.height) / 2
        var p = Path()
        switch kind {
        case .dot:
            p.addEllipse(in: CGRect(x: c.x - r * 0.8, y: c.y - r * 0.8, width: r * 1.6, height: r * 1.6))
        case .square:
            p.addRoundedRect(in: CGRect(x: c.x - r * 0.72, y: c.y - r * 0.72, width: r * 1.44, height: r * 1.44), cornerSize: CGSize(width: 1, height: 1))
        case .triangle:
            p.move(to: CGPoint(x: c.x, y: c.y - r))
            p.addLine(to: CGPoint(x: c.x + r * 0.9, y: c.y + r * 0.65))
            p.addLine(to: CGPoint(x: c.x - r * 0.9, y: c.y + r * 0.65))
            p.closeSubpath()
        case .diamond:
            p.move(to: CGPoint(x: c.x, y: c.y - r))
            p.addLine(to: CGPoint(x: c.x + r, y: c.y))
            p.addLine(to: CGPoint(x: c.x, y: c.y + r))
            p.addLine(to: CGPoint(x: c.x - r, y: c.y))
            p.closeSubpath()
        case .cross:
            p.move(to: CGPoint(x: c.x - r * 0.7, y: c.y - r * 0.7)); p.addLine(to: CGPoint(x: c.x + r * 0.7, y: c.y + r * 0.7))
            p.move(to: CGPoint(x: c.x + r * 0.7, y: c.y - r * 0.7)); p.addLine(to: CGPoint(x: c.x - r * 0.7, y: c.y + r * 0.7))
        }
        return p
    }
}

extension RunKind {
    var mark: MarkKind {
        switch self {
        case .easy: .dot
        case .long: .square
        case .quality: .triangle
        case .race: .diamond
        }
    }
}
