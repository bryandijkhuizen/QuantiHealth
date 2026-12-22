import SwiftUI
import VitaskateUI

// Ontwerp: prototype/ManualLaps.dc.html, schermen/24-Count-laps-yourself.png
public struct ManualLapsModel {
    /// Totale tijd van de sessie.
    public var time = "5:37"
    public var laps = "7"
    public init() {}

    public static let sample = ManualLapsModel()
}

public struct ManualLapsActions {
    public var tap: () -> Void = {}
    public var undo: () -> Void = {}
    public var end: () -> Void = {}
    public init() {}
}

/// Dit scherm scrolt niet: het grote vlak vult alle ruimte die over is. Daarom staat het niet in `Screen`.
public struct ManualLapsScreen: View {
    let m: ManualLapsModel, on: ManualLapsActions
    public init(_ model: ManualLapsModel, on: ManualLapsActions = ManualLapsActions()) { m = model; self.on = on }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                T("You count").inter(16, 600)
                Spacer(minLength: 8)
                V(m.time).grotesk(20)
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))

            VStack(spacing: 12) {
                Button(action: on.tap) {
                    VStack(spacing: 4) {
                        T("Laps").inter(20, 600, line: 26)
                        BigCount(text: m.laps)
                        T("Tap anywhere at the lap line").inter(20, 600, line: 28).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.onProduct).padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.product, in: RoundedRectangle(cornerRadius: 24, style: .circular))
                }
                .buttonStyle(.bare)
                HStack(spacing: 8) {
                    Button(action: on.undo) { T("Undo lap") }.buttonStyle(BtnStyle())
                    Button(action: on.end) { T("End") }.buttonStyle(BtnStyle())
                }
            }
            .padding(EdgeInsets(top: 20, leading: 16, bottom: 24, trailing: 16))
        }
        .foregroundStyle(.ink).font(VSFont.inter(16))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.ground)
    }
}

/// Het grote rondecijfer. In het ontwerp staat het in een knop, en daar zijn de cijfers niet even breed
/// (de gedeelde `.grotesk` zet altijd tabelcijfers aan). Daarom hier een eigen letter zonder die instelling.
private struct BigCount: View {
    let text: String
    private static let size: CGFloat = 136, line: CGFloat = 140
    private static let font: CTFont = {
        VSFont.register()
        let wght = NSNumber(value: 0x77676874 as UInt32)
        let attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: "Space Grotesk", kCTFontVariationAttribute: [wght: NSNumber(value: 600)]]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
    }()

    var body: some View {
        let ascent = CTFontGetAscent(Self.font).rounded(), descent = CTFontGetDescent(Self.font).rounded()
        let baseline = (Self.line - ascent - descent) / 2 + ascent
        ZStack(alignment: .top) {
            Color.clear
            V(text).font(Font(Self.font)).tracking(-0.03 * Self.size).lineLimit(1).fixedSize()
                .alignmentGuide(.top) { $0[.firstTextBaseline] - baseline }
        }
        .frame(height: Self.line)
    }
}
