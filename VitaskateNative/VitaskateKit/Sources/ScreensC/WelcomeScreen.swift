import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Welcome.dc.html, schermen/14-Welcome.png
public struct WelcomeModel {
    /// Welke toestemmingen al gegeven zijn.
    public var motion = true, location = false, health = false, watch = false
    public init() {}
    public static let sample = WelcomeModel()
}

public struct WelcomeActions {
    public var motion: () -> Void = {}
    public var location: () -> Void = {}
    public var health: () -> Void = {}
    public var watch: () -> Void = {}
    public var next: () -> Void = {}
    public init() {}
}

public struct WelcomeScreen: View {
    let m: WelcomeModel, on: WelcomeActions
    public init(_ model: WelcomeModel, on: WelcomeActions = WelcomeActions()) { m = model; self.on = on }

    private static let stroke = "M12 50C28 52 40 46 32 35C24 24 34 16 49.700 14.300"

    public var body: some View {
        Screen(gap: 24, padding: EdgeInsets(top: 48, leading: 20, bottom: 24, trailing: 20)) {
            EmptyView()
        } content: {
            Svg(88, 88, viewBox: CGRect(x: 0, y: 0, width: 64, height: 64), [
                .circle(32, 32, r: 25, stroke: .productText, width: 6.5),
                .path(Self.stroke, stroke: .ground, width: 14, cap: .round),
                .path(Self.stroke, stroke: .ink, width: 6.5, cap: .round),
                .circle(49.7, 14.3, r: 7.5, stroke: .ground, fill: .productText, width: 4),
            ])
            .accessibilityHidden(false).accessibilityLabel(V("Vitaskate"))

            VStack(alignment: .leading, spacing: 12) {
                // Elke regel apart: de letter is hoger dan de regelhoogte van 44.
                VStack(alignment: .leading, spacing: 0) {
                    let lines = L("You skate.\nWe count.").split(separator: "\n")
                    ForEach(lines.indices, id: \.self) { i in V(String(lines[i])).grotesk(40, line: 44, em: -0.01) }
                }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                T("Laps on the rink, kilometres on the road. On ice and on wheels.").body16().mut()
            }

            VStack(spacing: 0) {
                item("Motion", "Counts corners and strokes", m.motion, on.motion, border: false)
                item("Location", "Outdoors: route, speed and lap line", m.location, on.location)
                item("Apple Health", "Heart rate in, your sessions out", m.health, on.health)
                item("Apple Watch", "Start and record from your wrist", m.watch, on.watch)
            }
            .padding(.horizontal, 16).padding(.vertical, 4).card()
        } footer: {
            VStack(spacing: 16) {
                Button(action: on.next) { T("Continue") }.buttonStyle(.pri)
                QuantivitaLine(text: T("a product by Quantivita"))
            }
            .padding(EdgeInsets(top: 0, leading: 20, bottom: 24, trailing: 20))
        }
    }

    private func item(_ title: String, _ sub: String, _ isOn: Bool, _ tap: @escaping () -> Void, border: Bool = true) -> some View {
        Button(action: tap) {
            TitledRow(T(title), T(sub)) {
                T(isOn ? "On" : "Allow").sm(600).foregroundStyle(isOn ? Tok.success : Tok.productText)
            }
            .row(border: border, minHeight: 72)
        }
        .buttonStyle(.bare)
    }
}
