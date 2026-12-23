import SwiftUI
import VitaskateUI

// Ontwerp: prototype/EmptyMain.dc.html, schermen/16-Skate-first-time.png
public struct EmptyMainModel {
    public var date = "Tuesday 22 December"
    /// 0 = ijs, 1 = inline
    public var sport = 0
    public init() {}
    public static let sample = EmptyMainModel()
}

public struct EmptyMainActions {
    public var pickSport: (Int) -> Void = { _ in }
    public var startLaps: () -> Void = {}
    public var startTour: () -> Void = {}
    public var setUpRink: () -> Void = {}
    /// Nil laat de knop weg, zoals in het ontwerp. De app zet hem erbij: anders kom je zonder sessie niet bij je profiel.
    public var settings: (() -> Void)?
    public var nav: (NavTab) -> Void = { _ in }
    public init() {}
}

public struct EmptyMainScreen: View {
    let m: EmptyMainModel, on: EmptyMainActions
    public init(_ model: EmptyMainModel, on: EmptyMainActions = EmptyMainActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    V(m.date).inter(14, 600).mut()
                    T("Skate").grotesk(40, line: 44).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                if let settings = on.settings {
                    Button(action: settings) {
                        Icon("M4 7h9M19 7h1M4 17h1M11 17h9", extra: [.circle(16, 7, r: 2.5, stroke: .current), .circle(8, 17, r: 2.5, stroke: .current)])
                    }
                    .buttonStyle(.rnd).accessibilityLabel(T("Settings"))
                }
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            Seg([L("Ice"), L("Inline")], selection: Binding(get: { m.sport }, set: on.pickSport), label: L("Discipline"))

            ZStack {
                Svg(318, 154, [
                    .path("M200 144H241A67 67 0 0 0 241 10H77A67 67 0 0 0 77 144Z", stroke: .raised, width: 13),
                    .path("M200 134V154", stroke: .productData, width: 4),
                ])
                VStack(spacing: 4) {
                    T("0 km").grotesk(28, line: 34)
                    T("Your season starts here").sm().mut()
                }
            }
            .frame(height: 154).frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .padding(20).card()

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    T("No rink nearby yet").inter(16, 600)
                    T("Just start. Your first tap on Lap sets the lap line, and we remember the rink.").smLines().mut()
                }
                Button(action: on.startLaps) { T("Start counting laps") }.buttonStyle(.pri)
                Button(action: on.startTour) { T("Skate a long stretch") }.buttonStyle(.sec)
            }
            .padding(16).card()

            Button(action: on.setUpRink) { T("Set up a rink first") }.buttonStyle(.sec)
        } footer: {
            NavBar(active: .skate, go: on.nav)
        }
    }
}
