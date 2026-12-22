import SwiftUI
import CoreText
import VitaskateUI

/// Zwart van het horlogescherm (#000000 in het ontwerp).
extension Tok {
    static let watchBlack = Tok(dark: 0x000000, light: 0x000000)
}

/// De opbouw van elk horlogescherm: vult het hele scherm (208 bij 248 in het ontwerp), met de titel linksboven.
/// De klok rechtsboven hoort bij het horloge zelf en zit hier niet in; zie `WatchChrome`.
public struct WatchScreen<Content: View>: View {
    let title: String?, pink: Bool, content: Content

    /// `pink`: het hele scherm in de productkleur met donkere tekst (ronde klaar, interval).
    public init(title: String? = nil, pink: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title; self.pink = pink; self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let title {
                V(title).inter(13, 600, line: 16).foregroundStyle(pink ? Tok.onProduct : Tok.productText).lineLimit(1)
                    .padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(EdgeInsets(top: 20, leading: 12, bottom: 12, trailing: 12))
        .foregroundStyle(pink ? Tok.onProduct : Tok.ink).font(WatchFont.inter(16, 400))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(pink ? Tok.product : Tok.watchBlack)
        // Het horloge is altijd donker.
        .environment(\.colorScheme, .dark)
    }
}

/// Wat het horloge zelf tekent: de klok rechtsboven. Alleen voor de vergelijking met het ontwerp, niet in de app.
public struct WatchChrome<Content: View>: View {
    let clock: String, pink: Bool, content: Content
    public init(clock: String, pink: Bool = false, @ViewBuilder content: () -> Content) {
        self.clock = clock; self.pink = pink; self.content = content()
    }
    public var body: some View {
        content.overlay(alignment: .topTrailing) {
            V(clock).inter(13, 600, line: 16).foregroundStyle(pink ? Tok.onProduct : Tok.muted)
                .padding(.top, 20).padding(.trailing, 18)
                .environment(\.colorScheme, .dark)
        }
    }
}

/// De regel onderin een lopend scherm: links een waarde, rechts de hartslag.
struct WatchFooter: View {
    let left: String, heart: String
    var body: some View {
        HStack(spacing: 0) {
            V(left).watchInter(16, 600)
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Icon("M12 20S4 15 4 9.500A4.200 4.200 0 0 1 12 7a4.200 4.200 0 0 1 8 2.500C20 15 12 20 12 20z", size: 16)
                V(heart).watchInter(16, 600)
            }
            .accessibilityElement(children: .combine).accessibilityLabel(Text(verbatim: L("Heart rate %@", heart)))
        }
        .padding(.bottom, 4)
    }
}

/// De brede knop onderin (Done, Start anyway).
struct WatchPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.inter(16, 600).foregroundStyle(.ink)
            .frame(maxWidth: .infinity, minHeight: 44).background(.raised, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Inter zoals het ontwerp van het horloge hem tekent: de vorm voor kleine letters (opsz 14), ook bij grotere tekst.
/// De gedeelde `.inter()` laat de vorm meegroeien met de grootte; daardoor valt tekst van 16 en groter net smaller uit dan in het ontwerp.
enum WatchFont {
    private static func tag(_ s: String) -> NSNumber { NSNumber(value: s.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }) }

    static func ct(_ size: CGFloat, _ weight: Int) -> CTFont {
        VSFont.register()
        let attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: "Inter",
            kCTFontVariationAttribute: [tag("wght"): NSNumber(value: weight), tag("opsz"): NSNumber(value: 14)],
            kCTFontFeatureSettingsAttribute: [[kCTFontOpenTypeFeatureTag: "tnum", kCTFontOpenTypeFeatureValue: 1]],
        ]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
    }

    static func inter(_ size: CGFloat, _ weight: Int) -> Font { Font(ct(size, weight)) }

    /// De breedte van een stuk tekst op één regel, onafgerond.
    static func width(_ text: String, _ font: CTFont) -> CGFloat {
        let s = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(s), nil, nil, nil))
    }
}

extension Text {
    /// Als `.inter()`, maar met de lettervorm van het horloge-ontwerp.
    func watchInter(_ size: CGFloat, _ weight: Int = 400, line: CGFloat? = nil) -> some View {
        font(WatchFont.inter(size, weight)).inter(size, weight, line: line)
    }
}

/// Een alinea die regels afbreekt zoals de browser: elk woord dat nog past blijft op de regel.
/// (Text van SwiftUI schuift zelf een woord door om een kort laatste regeltje te vermijden; het ontwerp doet dat niet.)
struct WatchParagraph: View {
    let text: String, size: CGFloat, line: CGFloat
    var body: some View {
        let words = text.split(separator: " ").map(String.init)
        let font = WatchFont.ct(size, 400)
        WordFlow(line: line, widths: words.map { WatchFont.width($0, font) }, space: WatchFont.width(" ", font)) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                V(word).watchInter(size, line: line).lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement().accessibilityLabel(Text(verbatim: text))
    }
}

private struct WordFlow: Layout {
    let line: CGFloat, widths: [CGFloat], space: CGFloat

    private func rows(_ width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, widest: CGFloat = 0
        for w in widths {
            if x > 0, x + space + w > width + 0.01 { x = 0; y += line }
            if x > 0 { x += space }
            points.append(CGPoint(x: x, y: y)); x += w; widest = max(widest, x)
        }
        return (points, CGSize(width: widest, height: widths.isEmpty ? 0 : y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rows(proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = rows(bounds.width).points
        for (i, v) in subviews.enumerated() where i < points.count {
            v.place(at: CGPoint(x: bounds.minX + points[i].x, y: bounds.minY + points[i].y), anchor: .topLeading, proposal: .unspecified)
        }
    }
}
