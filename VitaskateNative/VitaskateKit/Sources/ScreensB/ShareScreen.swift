import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Share.dc.html, schermen/13-Share.png
public struct ShareModel {
    public var place = "Elfstedenhal"
    public var count = "25"
    /// Wat er onder het grote getal staat (Engelse sleutel).
    public var countName = "laps"
    public var stats = [StatB("Distance", "10.0", "km"), StatB("Time", "19:15"), StatB("Best lap", "43.8", "s")]
    /// 0 = afbeelding, 1 = rondetijden
    public var kind = 0
    public init() {}

    public static let sample = ShareModel()

    var note: String {
        kind == 1 ? L("A table with all %@ lap times, for your trainer or your own spreadsheet.", count)
            : L("A picture for your group chat. Your start and end point stay hidden on long stretches.")
    }
}

public struct ShareActions {
    public var back: () -> Void = {}
    public var pickKind: (Int) -> Void = { _ in }
    public var share: () -> Void = {}
    public var savePhoto: () -> Void = {}
    public init() {}
}

public struct ShareScreen: View {
    let m: ShareModel, on: ShareActions
    public init(_ model: ShareModel, on: ShareActions = ShareActions()) { m = model; self.on = on }

    static let track = "M200 144H241A67 67 0 0 0 241 10H77A67 67 0 0 0 77 144Z"
    static let swoosh = "M12 50C28 52 40 46 32 35C24 24 34 16 49.700 14.300"

    public var body: some View {
        Screen {
            VStack(alignment: .leading, spacing: 0) {
                BackBar("Session", back: on.back)
                T("Share your session").grotesk(28, line: 34).accessibilityAddTraits(.isHeader)
                    .padding(EdgeInsets(top: 4, leading: 20, bottom: 0, trailing: 20))
            }
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 0) {
                    V(m.place).grotesk(20)
                    Spacer(minLength: 8)
                    Svg(36, 36, viewBox: CGRect(x: 0, y: 0, width: 64, height: 64), [
                        .circle(32, 32, r: 25, stroke: .productText, width: 6.5),
                        .path(Self.swoosh, stroke: .surface, width: 14, cap: .round),
                        .path(Self.swoosh, stroke: .ink, width: 6.5, cap: .round),
                        .circle(49.7, 14.3, r: 7.5, stroke: .surface, fill: .productText, width: 4),
                    ])
                }
                // In het ontwerp staat de baan links (294 breed) en het getal in het midden van de kaart.
                ZStack(alignment: .topLeading) {
                    Svg(294, 142, viewBox: CGRect(x: 0, y: 0, width: 318, height: 154), [
                        .path(Self.track, stroke: .productData, width: 13),
                        .path("M200 134V154", stroke: .ink, width: 3),
                    ])
                    VStack(spacing: 0) {
                        V(m.count).grotesk(56, line: 56)
                        T(m.countName).sm().mut()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 142)
                .accessibilityElement(children: .combine)
                StatGrid(m.stats, columns: 3)
            }
            .padding(24).card()

            Seg([L("Image"), L("Lap times")], selection: Binding(get: { m.kind }, set: on.pickKind), label: L("What to show"))
            V(m.note).sm().mut().frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading).padding(.horizontal, 4)
        } footer: {
            BottomButtons(spacing: 12) {
                Button(action: on.share) { T("Share") }.buttonStyle(.pri)
                Button(action: on.savePhoto) { T("Save to Photos") }.buttonStyle(.secBig)
            }
        }
    }
}
