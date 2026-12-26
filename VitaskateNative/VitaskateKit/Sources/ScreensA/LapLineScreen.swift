import SwiftUI
import VitaskateUI

// Ontwerp: prototype/LapLine.dc.html, schermen/03-Set-your-lap-line.png
public struct LapLineModel {
    /// Waar de finishlijn op de baan ligt: 0...1 rond de baan, 0 is de plek uit het ontwerp (onderaan, rechts van het midden).
    public var position = 0.0
    /// Lengte van een ronde in meters.
    public var length = "400"
    public var outdoor = false
    /// De richting waarin je bij de lijn schaatst, zoals "90° E". Alleen voor de getekende baan op Strava;
    /// nil laat het vak weg, zoals in het ontwerp.
    public var course: String?
    public init() {}

    public static let sample = LapLineModel()
}

public struct LapLineActions {
    public var back: () -> Void = {}
    /// Nieuwe plek van de lijn, 0...1.
    public var move: (Double) -> Void = { _ in }
    public var here: () -> Void = {}
    public var shorter: () -> Void = {}
    public var longer: () -> Void = {}
    /// 0 = binnen, 1 = buiten
    public var pickType: (Int) -> Void = { _ in }
    public var check: () -> Void = {}
    /// De richting bij de lijn een stap tegen de klok in of met de klok mee.
    public var turnLeft: () -> Void = {}
    public var turnRight: () -> Void = {}
    public init() {}
}

public struct LapLineScreen: View {
    let m: LapLineModel, on: LapLineActions
    public init(_ model: LapLineModel, on: LapLineActions = LapLineActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            BackHeader(back: T("Rinks"), title: T("Set your lap line"),
                       note: T("Once per rink. After that, laps count by themselves."), action: on.back)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                ZStack(alignment: .top) {
                    Svg(326, 170, viewBox: CGRect(x: -4, y: -8, width: 326, height: 170), [
                        .path(rinkTrack, stroke: .raised, width: 22),
                        .path(rinkTrack, stroke: .muted, width: 1.5, dash: [5, 6]),
                        .path(Self.marker(m.position), stroke: .productData, width: 5, cap: .round),
                    ])
                    .padding(.top, 10)
                    V(m.length + " m").grotesk(28).padding(.top, 64)
                    T("per lap").inter(14).mut().padding(.top, 100)
                }
                .frame(maxWidth: .infinity).frame(height: 190, alignment: .top)
                .accessibilityElement(children: .combine).accessibilityLabel(T("Rink with your lap line"))

                T("Move the line around the rink").sm(600)
                LineSlider(value: m.position, change: on.move)
                Button(action: on.here) { T("Put it where I am now") }.buttonStyle(.sec)
            }
            .padding(16).card()

            HStack(spacing: 12) {
                T("Lap length").inter(16, 600).frame(maxWidth: .infinity, alignment: .leading)
                Button(action: on.shorter) { Icon("M5 12h14", size: 18, width: 2.4) }
                    .buttonStyle(.rnd).accessibilityLabel(T("Shorter"))
                V(m.length + " m").grotesk(20).lineLimit(1).frame(width: 68)
                Button(action: on.longer) { Icon("M12 5v14M5 12h14", size: 18, width: 2.4) }
                    .buttonStyle(.rnd).accessibilityLabel(T("Longer"))
            }
            .padding(16).card()

            VStack(alignment: .leading, spacing: 12) {
                Seg([L("Indoor"), L("Outdoor")], selection: Binding(get: { m.outdoor ? 1 : 0 }, set: on.pickType), label: L("Rink type"))
                T(m.outdoor ? "Outdoors, GPS sees you cross the line. The corners you make confirm it."
                    : "Indoors, GPS is weak under the roof. We count your two corners instead, so times are a close estimate.")
                    .sm().mut().frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
            }
            .padding(16).card()

            if let c = m.course {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        T("Direction at the line").inter(16, 600).frame(maxWidth: .infinity, alignment: .leading)
                        Button(action: on.turnLeft) { Icon("M5 12h14", size: 18, width: 2.4) }
                            .buttonStyle(.rnd).accessibilityLabel(T("Turn left"))
                        V(c).grotesk(20).lineLimit(1).frame(width: 84)
                        Button(action: on.turnRight) { Icon("M12 5v14M5 12h14", size: 18, width: 2.4) }
                            .buttonStyle(.rnd).accessibilityLabel(T("Turn right"))
                    }
                    T("The way you skate when you cross the line: 0° is north, 90° is east. Strava uses it to draw an indoor rink the right way round.")
                        .sm().mut()
                }
                .padding(16).card()
            }
        } footer: {
            Button(action: on.check) { T("Skate one lap to check") }.buttonStyle(.pri)
                .padding(EdgeInsets(top: 0, leading: 16, bottom: 24, trailing: 16))
        }
    }

    /// Het streepje dwars op de baan, op deel `p` (0...1) van de omtrek.
    static func marker(_ p: Double) -> String {
        let a = 164.0, r = 67.0, c = Double.pi * r, total = 2 * a + 2 * c
        let d = min(max(p, 0), 0.9999) * total
        var x = 0.0, y = 0.0, g = 90.0
        if d < 41 { x = 200 + d; y = 144 }
        else if d < 41 + c { let t = (d - 41) / r; x = 241 + r * sin(t); y = 77 + r * cos(t); g = 90 - t * 180 / .pi }
        else if d < 41 + c + a { x = 241 - (d - 41 - c); y = 10 }
        else if d < 41 + 2 * c + a { let t = (d - 41 - c - a) / r; x = 77 - r * sin(t); y = 77 - r * cos(t); g = 90 - t * 180 / .pi }
        else { x = 77 + (d - 41 - 2 * c - a); y = 144 }
        let dx = 16 * cos(g * .pi / 180), dy = 16 * sin(g * .pi / 180)
        return String(format: "M%.2f %.2fL%.2f %.2f", x - dx, y - dy, x + dx, y + dy)
    }
}

/// De schuif uit het ontwerp (input type=range): 44 hoog, spoor van 8, knop van 15.
struct LineSlider: View {
    let value: Double
    let change: (Double) -> Void

    static let track = Tok(dark: 0x3B3B3B, light: 0xEFEFEF)
    static let edge = Tok(dark: 0x858585, light: 0xB2B2B2)

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, x = 0.5 + min(max(value, 0), 1) * (w - 16)
            ZStack(alignment: .leading) {
                Capsule().fill(Self.track).overlay { Capsule().strokeBorder(Self.edge, lineWidth: 1) }
                    .frame(height: 8).padding(.horizontal, 1)
                Capsule().fill(Tok.productData).frame(width: x + 7.5, height: 8).padding(.leading, 1)
                Circle().fill(Tok.productData).frame(width: 15, height: 15).offset(x: x)
            }
            .frame(height: 44).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in change(min(max((v.location.x - 8) / (w - 16), 0), 1)) })
        }
        .frame(height: 44)
        .accessibilityElement().accessibilityLabel(T("Move the line around the rink"))
        .accessibilityValue(V("\(Int((value * 100).rounded())) %"))
        .accessibilityAdjustableAction { d in change(min(max(value + (d == .increment ? 0.01 : -0.01), 0), 1)) }
    }
}
