import SwiftUI
import CoreText

/// class "sm" die regels afbreekt zoals de browser: zoveel woorden per regel als er passen.
/// SwiftUI verdeelt tekst van twee regels zelf anders (het laatste woord blijft niet alleen staan).
public struct WrappedSm: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        let words = text.split(separator: " ").map(String.init)
        WordFlow(words: words, line: 20) {
            ForEach(words.indices, id: \.self) { V(words[$0]).sm().fixedSize() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(V(text))
    }
}

/// Zet woorden achter elkaar en begint een nieuwe regel als een woord niet meer past.
/// De plek van elk woord komt uit de letter zelf (Inter 14), zodat de afstanden gelijk zijn aan doorlopende tekst.
private struct WordFlow: Layout {
    let words: [String]
    let line: CGFloat

    private static let font: CTFont = {
        VSFont.register()
        func tag(_ s: String) -> NSNumber { NSNumber(value: s.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }) }
        let attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: "Inter",
            kCTFontVariationAttribute: [tag("wght"): NSNumber(value: 400), tag("opsz"): NSNumber(value: 14)],
            kCTFontFeatureSettingsAttribute: [[kCTFontOpenTypeFeatureTag: "tnum", kCTFontOpenTypeFeatureValue: 1]],
        ]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), 14, nil)
    }()

    private func measure(_ s: String) -> CGFloat {
        let a = NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): Self.font])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(a), nil, nil, nil)
    }

    private func place(width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], start = 0, y: CGFloat = 0, widest: CGFloat = 0
        for i in words.indices {
            if i > start, measure(words[start...i].joined(separator: " ")) > width + 0.01 { start = i; y += line }
            points.append(CGPoint(x: i > start ? measure(words[start..<i].joined(separator: " ") + " ") : 0, y: y))
            widest = max(widest, measure(words[start...i].joined(separator: " ")))
        }
        return (points, CGSize(width: widest, height: words.isEmpty ? 0 : y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = place(width: bounds.width).points
        for (v, p) in zip(subviews, points) {
            v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading, proposal: .unspecified)
        }
    }
}
