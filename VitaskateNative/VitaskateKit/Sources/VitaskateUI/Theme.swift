import SwiftUI
import CoreText

// Kleuren uit design-tokens.json. Elke kleur heeft een donkere en een lichte waarde.
public struct Tok: ShapeStyle, Sendable {
    let dark: UInt32, light: UInt32
    var darkAlpha: Double = 1, lightAlpha: Double = 1
    var isCurrent = false

    public init(dark: UInt32, light: UInt32) { self.dark = dark; self.light = light }
    public init(dark: UInt32, _ da: Double, light: UInt32, _ la: Double) {
        self.dark = dark; self.light = light; darkAlpha = da; lightAlpha = la
    }

    public func alpha(_ a: Double) -> Tok { var t = self; t.darkAlpha *= a; t.lightAlpha *= a; return t }

    public func color(_ scheme: ColorScheme) -> Color {
        let v = scheme == .dark ? dark : light
        return Color(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255,
                     blue: Double(v & 255) / 255, opacity: scheme == .dark ? darkAlpha : lightAlpha)
    }
    public func resolve(in env: EnvironmentValues) -> Color { color(env.colorScheme) }

    public static let ground = Tok(dark: 0x0B0F14, light: 0xE6E9E0)
    public static let surface = Tok(dark: 0x121821, light: 0xF4F5F0)
    public static let raised = Tok(dark: 0x1A222D, light: 0xD9DDD1)
    public static let line = Tok(dark: 0xFFFFFF, 0.10, light: 0x0B0F14, 0.14)
    public static let ink = Tok(dark: 0xF4F6F8, light: 0x0B0F14)
    public static let muted = Tok(dark: 0xA9B3C1, light: 0x4B5563)
    /// Vlakken in de productkleur, zoals de hoofdknop. In beide thema's gelijk.
    public static let product = Tok(dark: 0xF7819F, light: 0xF7819F)
    /// Tekst en pictogrammen in de productkleur.
    public static let productText = Tok(dark: 0xF7819F, light: 0xA3234A)
    /// Grafieken, de baan en andere gegevens in de productkleur.
    public static let productData = Tok(dark: 0xF7819F, light: 0xC9446C)
    /// Tekst op een vlak in de productkleur. In beide thema's donker.
    public static let onProduct = Tok(dark: 0x0B0F14, light: 0x0B0F14)
    public static let success = Tok(dark: 0x5EE08A, light: 0x166534)
    public static let summit = Tok(dark: 0xFFB27A, light: 0xA0480C)
    public static let danger = Tok(dark: 0xFF9C9C, light: 0xB42318)
    public static let sky = Tok(dark: 0x5EC8FF, light: 0x0369A1)
    public static let teal = Tok(dark: 0x4FE3C1, light: 0x0F766E)
    public static let clear = Tok(dark: 0, 0, light: 0, 0)
    /// De kleur van de omringende tekst (currentColor in het ontwerp).
    public static let current: Tok = { var t = Tok(dark: 0, light: 0); t.isCurrent = true; return t }()
}

public extension ShapeStyle where Self == Tok {
    static var ground: Tok { .ground }
    static var surface: Tok { .surface }
    static var raised: Tok { .raised }
    static var line: Tok { .line }
    static var ink: Tok { .ink }
    static var muted: Tok { .muted }
    static var product: Tok { .product }
    static var productText: Tok { .productText }
    static var productData: Tok { .productData }
    static var onProduct: Tok { .onProduct }
    static var success: Tok { .success }
    static var summit: Tok { .summit }
    static var danger: Tok { .danger }
    static var sky: Tok { .sky }
    static var teal: Tok { .teal }
}

// MARK: - Letters

public enum VSFont {
    private static let registered: Bool = {
        for name in ["Inter", "SpaceGrotesk"] {
            if let url = Bundle.module.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        return true
    }()

    /// Roep dit één keer aan bij het starten van de app.
    public static func register() { _ = registered }

    private static func tag(_ s: String) -> NSNumber {
        NSNumber(value: s.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
    }

    private static var cache: [String: CTFont] = [:]
    private static let lock = NSLock()

    static func ct(_ family: String, size: CGFloat, weight: Int) -> CTFont {
        register()
        let key = "\(family)-\(size)-\(weight)"
        lock.lock(); defer { lock.unlock() }
        if let f = cache[key] { return f }
        var variation: [NSNumber: NSNumber] = [tag("wght"): NSNumber(value: weight)]
        // Het ontwerp laadt Inter zonder de as voor optische grootte: overal de vorm voor kleine tekst.
        if family == "Inter" { variation[tag("opsz")] = 14 }
        let attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: variation,
            // Cijfers even breed, zodat tijden niet verspringen.
            kCTFontFeatureSettingsAttribute: [[kCTFontOpenTypeFeatureTag: "tnum", kCTFontOpenTypeFeatureValue: 1]],
        ]
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
        cache[key] = font
        return font
    }

    public static func inter(_ size: CGFloat, _ weight: Int = 400) -> Font { Font(ct("Inter", size: size, weight: weight)) }
    public static func grotesk(_ size: CGFloat, _ weight: Int = 600) -> Font { Font(ct("Space Grotesk", size: size, weight: weight)) }
}

public extension View {
    /// Inter. `line` is de regelhoogte in punten (line-height), `em` de letterafstand in em (letter-spacing).
    func inter(_ size: CGFloat, _ weight: Int = 400, line: CGFloat? = nil, em: CGFloat = 0) -> some View {
        modifier(TextStyle(ct: VSFont.ct("Inter", size: size, weight: weight), size: size, line: line, em: em))
    }
    /// Space Grotesk, voor titels en cijfers (class "num", altijd 600 tenzij anders).
    func grotesk(_ size: CGFloat, _ weight: Int = 600, line: CGFloat? = nil, em: CGFloat = 0) -> some View {
        modifier(TextStyle(ct: VSFont.ct("Space Grotesk", size: size, weight: weight), size: size, line: line, em: em))
    }
    /// class "sm": 14/20.
    func sm(_ weight: Int = 400) -> some View { inter(14, weight, line: 20) }
    /// class "lbl": klein kopje in hoofdletters. Kleur standaard gedempt.
    func lbl() -> some View { inter(12, 600, line: 16, em: 0.08).textCase(.uppercase).foregroundStyle(.muted) }
    /// class "mut".
    func mut() -> some View { foregroundStyle(.muted) }
}

/// Regelhoogte zoals in CSS: de ruimte die over is (of tekortkomt) gaat half boven en half onder de letters.
/// Zonder `line` geldt de gewone regelhoogte van de browser: stok en staart elk afgerond op hele punten.
struct TextStyle: ViewModifier {
    let ct: CTFont, size: CGFloat, line: CGFloat?, em: CGFloat
    func body(content: Content) -> some View {
        let natural = CTFontGetAscent(ct) + CTFontGetDescent(ct) + CTFontGetLeading(ct)
        let target = line ?? (CTFontGetAscent(ct).rounded() + CTFontGetDescent(ct).rounded() + CTFontGetLeading(ct).rounded())
        let spacing = max(0, target - natural)
        LineBox(line: target, natural: natural, spacing: spacing, ascent: CTFontGetAscent(ct).rounded(), descent: CTFontGetDescent(ct).rounded()) {
            content.font(Font(ct)).tracking(em * size).lineSpacing(spacing)
        }
    }
}

/// Geeft tekst precies `line` hoogte per regel en zet de letters in het midden daarvan.
struct LineBox: Layout {
    let line: CGFloat, natural: CGFloat, spacing: CGFloat, ascent: CGFloat, descent: CGFloat

    private func lines(_ h: CGFloat) -> CGFloat { max(1, ((h + spacing) / (natural + spacing)).rounded()) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let v = subviews.first else { return .zero }
        let s = v.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: s.width, height: lines(s.height) * line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let v = subviews.first else { return }
        let s = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        // De browser zet de grondlijn op: halve restruimte plus de afgeronde stokhoogte.
        let baseline = (line - ascent - descent) / 2 + ascent
        let own = v.dimensions(in: ProposedViewSize(width: bounds.width, height: nil))[.firstTextBaseline]
        v.place(at: CGPoint(x: bounds.minX, y: bounds.minY + baseline - own), anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: s.height))
    }
}

// MARK: - Omgeving

private struct StaticKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    /// Waar als het scherm als afbeelding wordt getekend: dan niet scrollen.
    var vsStatic: Bool {
        get { self[StaticKey.self] }
        set { self[StaticKey.self] = newValue }
    }
}

/// Vertaalde tekst uit dit pakket. De sleutel is de Engelse tekst uit het ontwerp.
public func T(_ key: String) -> Text { Text(LocalizedStringKey(key), bundle: .module) }
/// Tekst die al klaar is (een naam, een getal) en niet vertaald wordt.
public func V(_ value: String) -> Text { Text(verbatim: value) }
