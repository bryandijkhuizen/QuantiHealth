import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Sessions.dc.html, schermen/09-Sessions.png
public struct SessionsModel {
    public struct Item {
        public var name: String, sub: String, distance: String, pace: String
        public init(_ name: String, _ sub: String, _ distance: String, _ pace: String) {
            self.name = name; self.sub = sub; self.distance = distance; self.pace = pace
        }
    }
    public struct Group {
        public var name: String, sum: String, items: [Item]
        public init(_ name: String, _ sum: String, _ items: [Item]) { self.name = name; self.sum = sum; self.items = items }
    }
    /// 0 = alles, 1 = ijs, 2 = inline
    public var filter = 0
    /// De maanden die bij het gekozen filter horen, nieuwste eerst.
    public var groups = [
        Group("December", "34.8 km on ice", [
            Item("Elfstedenhal", "Today, 25 laps", "10.0 km", "46.2 s"),
            Item("Elfstedenhal", "Sat 19 Dec, 20 laps", "8.0 km", "47.2 s"),
            Item("Thialf", "Sun 13 Dec, 24 laps", "9.6 km", "46.9 s"),
            Item("Outdoor rink Groningen", "Tue 8 Dec, 18 laps", "7.2 km", "48.4 s"),
        ]),
        Group("September", "71.3 km inline", [
            Item("Leeuwarden – Dokkum", "Sun 27 Sep, long stretch", "24.6 km", "21.6 km/h"),
            Item("Loop along the canal", "Wed 23 Sep, 12 laps of 1.24 km", "14.9 km", "22.4 km/h"),
            Item("Round Leeuwarden", "Sat 19 Sep, long stretch", "31.8 km", "20.9 km/h"),
        ]),
    ]
    public init() {}

    public static let sample = SessionsModel()
}

public struct SessionsActions {
    public var pickFilter: (Int) -> Void = { _ in }
    /// Groep en regel, beide vanaf 0.
    public var open: (Int, Int) -> Void = { _, _ in }
    public var nav: (NavTab) -> Void = { _ in }
    public init() {}
}

public struct SessionsScreen: View {
    let m: SessionsModel, on: SessionsActions
    public init(_ model: SessionsModel, on: SessionsActions = SessionsActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            T("Sessions").grotesk(40, line: 44).accessibilityAddTraits(.isHeader)
                .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            Seg([L("All"), L("Ice"), L("Inline")], selection: Binding(get: { m.filter }, set: on.pickFilter), label: L("Filter"))
            ForEach(m.groups.indices, id: \.self) { g in
                let group = m.groups[g]
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        V(group.name).grotesk(20, line: 26).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        V(group.sum).sm().mut()
                    }
                    .padding(.bottom, 12)
                    ForEach(group.items.indices, id: \.self) { i in
                        let x = group.items[i]
                        Button { on.open(g, i) } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    V(x.name).inter(16, 600)
                                    V(x.sub).sm().mut()
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                VStack(alignment: .trailing, spacing: 2) {
                                    V(x.distance).grotesk(16)
                                    V(x.pace).sm().mut()
                                }
                                .fixedSize()
                            }
                            .row(minHeight: 68)
                        }
                        .buttonStyle(.bare)
                    }
                }
                .padding(EdgeInsets(top: 16, leading: 16, bottom: 4, trailing: 16)).card()
            }
        } footer: {
            NavBar(active: .sessions, go: on.nav)
        }
    }
}
