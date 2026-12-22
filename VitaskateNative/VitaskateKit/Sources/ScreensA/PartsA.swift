import SwiftUI
import VitaskateUI

/// "pri" of "sec" met een eigen hoogte en lettergrootte (de grote knoppen onderin de live-schermen).
struct BtnStyle: ButtonStyle {
    var primary = false
    var height: CGFloat = 64
    var size: CGFloat = 16
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .inter(size, 600).foregroundStyle(primary ? Tok.onProduct : Tok.ink).multilineTextAlignment(.center)
            .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: height)
            .background(primary ? Tok.product : Tok.raised, in: RoundedRectangle(cornerRadius: 12, style: .circular))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Eén cijfer met een naam erboven (class "v" met "u" voor de eenheid).
struct Stat: View {
    let label: Text, value: String
    var unit: Text? = nil
    var icon: String? = nil
    init(_ label: Text, _ value: String, _ unit: Text? = nil, icon: String? = nil) {
        self.label = label; self.value = value; self.unit = unit; self.icon = icon
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if let icon { Icon(icon, size: 16) }
                label.sm().lineLimit(1)
            }
            .foregroundStyle(.muted)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                V(unit == nil ? value : value + " ").grotesk(24, line: 28)
                if let unit { unit.inter(14, 600).mut() }
            }
            .lineLimit(1).fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    static let heart = "M12 20S4 15 4 9.500A4.200 4.200 0 0 1 12 7a4.200 4.200 0 0 1 8 2.500C20 15 12 20 12 20z"
}

/// Raster met gelijke kolommen en 16 ertussen.
struct StatGrid: View {
    let columns: Int, stats: [Stat]
    var body: some View {
        VStack(spacing: 16) {
            ForEach(Array(stride(from: 0, to: stats.count, by: columns)), id: \.self) { i in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(i..<min(i + columns, stats.count), id: \.self) { stats[$0] }
                }
            }
        }
    }
}

/// Melding in een kaart: waarschuwing (met rand) of goed nieuws.
struct Notice: View {
    let title: String, note: String
    var warning = true
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if warning { Icon("M12 4 2.500 20h19zM12 10v4M12 17h.01") }
                else { Icon("m5 12.500 4.500 4.500L19 7.500", width: 2.4) }
            }
            .foregroundStyle(warning ? Tok.summit : Tok.success)
            VStack(alignment: .leading, spacing: 2) {
                if warning { V(title).inter(16, 600, line: 22) } else { V(title).inter(16, 600) }
                V(note).sm().mut()
            }
        }
        .padding(warning ? 17 : 16).card().outline(warning ? .summit : .clear, radius: 16)
        .accessibilityElement(children: .combine)
    }
}

/// Kop met een link terug, een titel en een regel uitleg.
struct BackHeader: View {
    let back: Text, title: Text, note: Text, action: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: action) {
                HStack(spacing: 4) { Icon("m15 5-7 7 7 7", size: 20); back.inter(16) }
                    .foregroundStyle(.productText).frame(minHeight: 44)
            }
            .buttonStyle(.bare).padding(EdgeInsets(top: 16, leading: 16, bottom: 0, trailing: 16))
            VStack(alignment: .leading, spacing: 4) {
                title.grotesk(28, line: 34)
                note.sm().mut()
            }
            .padding(EdgeInsets(top: 4, leading: 20, bottom: 0, trailing: 20))
        }
    }
}

/// De getekende kaart met de route boven in de tochtschermen. In de app komt hier de echte kaart.
struct MapArt: View {
    let height: CGFloat
    /// Waar als de GPS weg is: het laatste stuk is dan een stippellijn.
    var lost = false

    static let road = Tok(dark: 0x2A3442, light: 0xC3C9BA)
    static let water = Tok(dark: 0x243348, light: 0xB9CDD3)

    var body: some View {
        GeometryReader { g in
            let s = max(g.size.width / 326, height / 220)
            let base = CGAffineTransform(translationX: (g.size.width - 326 * s) / 2, y: (height - 220 * s) / 2).scaledBy(x: s, y: s)
            let route = base.translatedBy(x: 26, y: 22).scaledBy(x: 0.84, y: 0.84)
            let k = s * 0.84
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Tok.raised)
                SvgPath.parse("M-10 60 90 80 200 40 340 70M-10 170 80 150 190 190 340 150M70-10 95 80 80 230M230-10 215 100 250 230")
                    .applying(base).stroke(Self.road, lineWidth: 5 * s)
                SvgPath.parse("M-10 120C60 100 90 140 150 118S260 70 340 105").applying(base).stroke(Self.water, lineWidth: 16 * s)
                if lost {
                    SvgPath.parse("M34 188C52 150 60 128 96 122S150 128 176 104").applying(route)
                        .stroke(Tok.productData, style: StrokeStyle(lineWidth: 5 * k, lineCap: .round))
                    SvgPath.parse("M176 104C200 82 214 74 246 62").applying(route)
                        .stroke(Tok.productData, style: StrokeStyle(lineWidth: 4 * k, lineCap: .round, dash: [1 * k, 10 * k]))
                    dot(176, 104, 7, route).fill(Tok.ink)
                } else {
                    SvgPath.parse("M34 188C52 150 60 128 96 122S150 128 176 104 214 74 246 62 280 44 292 30").applying(route)
                        .stroke(Tok.productData, style: StrokeStyle(lineWidth: 5 * k, lineCap: .round, lineJoin: .round))
                    dot(292, 30, 9, route).fill(Tok.ink)
                    dot(292, 30, 9, route).stroke(Tok.productData, lineWidth: 4 * k)
                    dot(34, 188, 6, route).fill(Tok.ink)
                }
            }
        }
        .frame(height: height).clipped()
        .accessibilityElement().accessibilityLabel(T("Route on a map"))
    }

    private func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ t: CGAffineTransform) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).applying(t)
    }
}

let rinkTrack = "M200 144H241A67 67 0 0 0 241 10H77A67 67 0 0 0 77 144Z"
