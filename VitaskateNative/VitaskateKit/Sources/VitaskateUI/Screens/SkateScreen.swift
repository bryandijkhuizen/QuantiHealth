import SwiftUI

// Ontwerp: prototype/Main.dc.html, schermen/01-Skate.png
public struct MainModel {
    public var date = "Tuesday 22 December"
    /// 0 = ijs, 1 = inline
    public var sport = 0
    public var seasonLabel = "Ice season"
    public var km = "186.4"
    public var goal = "400"
    /// Deel van het doel dat gehaald is, 0...1.
    public var progress = 0.466
    public var a = "466", aName = "Laps"
    public var b = "17"
    public var c = "44.1", cName = "Best lap (s)"
    public var place = "Elfstedenhal", placeInfo = "400 m rink, lap line saved"
    public var primary = "Start counting laps"
    public var lastWhen = "Sat 19 Dec", last = "20 laps, 8.0 km in 15:44", lastNote = "Average lap 47.2 s"
    public init() {}

    public static let sample = MainModel()
    public static let sampleInline: MainModel = {
        var m = MainModel()
        m.sport = 1; m.seasonLabel = "Inline season"; m.km = "412"; m.goal = "500"; m.progress = 0.824
        m.a = "21.6"; m.aName = "Average km/h"; m.b = "19"; m.c = "38.2"; m.cName = "Longest (km)"
        m.place = "Free route"; m.placeInfo = "GPS, no lap line needed"; m.primary = "Start a tour"
        m.lastWhen = "Sun 27 Sep"; m.last = "Leeuwarden – Dokkum, 24.6 km in 1:08:20"; m.lastNote = "Average 21.6 km/h"
        return m
    }()
}

public struct MainActions {
    public var gear: () -> Void = {}
    public var settings: () -> Void = {}
    public var pickSport: (Int) -> Void = { _ in }
    public var place: () -> Void = {}
    public var start: () -> Void = {}
    public var setup: () -> Void = {}
    public var last: () -> Void = {}
    public var nav: (NavTab) -> Void = { _ in }
    public init() {}
}

public struct MainScreen: View {
    let m: MainModel, on: MainActions
    public init(_ model: MainModel, on: MainActions = MainActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    V(m.date).inter(14, 600).mut()
                    T("Skate").grotesk(40, line: 44, em: -0.01)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button(action: on.gear) { Icon("M6 3h6l1 5c4 .500 6 1.800 6 5H6zM9 13v5M16 13v5M4 18h15l2-1.500") }
                        .buttonStyle(.rnd).accessibilityLabel(T("Your skates"))
                    Button(action: on.settings) {
                        Icon("M4 7h9M19 7h1M4 17h1M11 17h9", extra: [.circle(16, 7, r: 2.5, stroke: .current), .circle(8, 17, r: 2.5, stroke: .current)])
                    }
                    .buttonStyle(.rnd).accessibilityLabel(T("Settings"))
                }
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            Seg([L("Ice"), L("Inline")], selection: Binding(get: { m.sport }, set: on.pickSport), label: L("Discipline"))

            VStack(spacing: 20) {
                ZStack {
                    Svg(318, 154, [
                        .path(Self.track, stroke: .raised, width: 13),
                        .path(Self.track, stroke: .productData, width: 13, cap: .round, trim: m.progress),
                        .path("M200 134V154", stroke: .ink, width: 3),
                    ])
                    VStack(spacing: 4) {
                        V(m.seasonLabel).lbl()
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            V(m.km + " ").grotesk(48, line: 48, em: -0.02)
                            T("km").inter(16, 600).mut()
                        }
                        V(L("of %@ km", m.goal)).sm().mut()
                    }
                }
                .frame(height: 154).frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)

                HStack(alignment: .top, spacing: 16) {
                    stat(m.a, m.aName); stat(m.b, L("Sessions")); stat(m.c, m.cName)
                }
                .padding(.top, 17).hairline(.top)
            }
            .padding(20).card()

            VStack(spacing: 8) {
                Button(action: on.place) {
                    HStack(spacing: 12) {
                        RinkIcon()
                        VStack(alignment: .leading, spacing: 2) {
                            V(m.place).inter(16, 600)
                            V(m.placeInfo).sm().mut()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Chevron()
                    }
                    .row(border: false)
                }
                .buttonStyle(.bare)
                Button(action: on.start) { V(m.primary) }.buttonStyle(.pri)
                Button(action: on.setup) { T("Choose another session") }.buttonStyle(.sec)
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 16, trailing: 16)).card()

            Button(action: on.last) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        T("Last session").grotesk(20, line: 26)
                        Spacer(minLength: 8)
                        V(m.lastWhen).sm().mut()
                    }
                    V(m.last).sm()
                    V(m.lastNote).sm().mut()
                }
                .padding(16).card()
            }
            .buttonStyle(.bare)
        } footer: {
            NavBar(active: .skate, go: on.nav)
        }
    }

    static let track = "M200 144H241A67 67 0 0 0 241 10H77A67 67 0 0 0 77 144Z"

    private func stat(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            V(value).grotesk(24, line: 28)
            V(name).sm().mut()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

public extension CatalogEntry {
    static let main: [CatalogEntry] = [CatalogEntry("01-Skate", MainScreen(.sample))]
}
