import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Rinks.dc.html, schermen/11-Rinks-and-routes.png
public struct RinksModel {
    public struct Rink {
        public var name: String, info: String
        /// Beste ronde, bijvoorbeeld "43.8 s". Wordt niet getoond als er nog geen finishlijn is.
        public var best: String
        public var hasLine: Bool
        public init(_ name: String, _ info: String, best: String = "", hasLine: Bool = true) {
            self.name = name; self.info = info; self.best = best; self.hasLine = hasLine
        }
    }
    public struct Route {
        public var name: String, info: String, best: String
        public init(_ name: String, _ info: String, best: String) { self.name = name; self.info = info; self.best = best }
    }
    public var rinks: [Rink] = [
        Rink("Elfstedenhal", "Indoor, 400 m", best: "43.8 s"),
        Rink("Thialf", "Indoor, 400 m", best: "44.1 s"),
        Rink("Outdoor rink Groningen", "Outdoor, 400 m", best: "46.0 s"),
        Rink("Village rink", "Natural ice, no lap line yet", hasLine: false),
    ]
    public var routes: [Route] = [
        Route("Leeuwarden – Dokkum", "Long stretch, 24.6 km", best: "1:08:20"),
        Route("Round Leeuwarden", "Long stretch, 31.8 km", best: "1:31:18"),
        Route("Loop along the canal", "Loop found by the app, 1.24 km", best: "3:14"),
    ]
    public init() {}
    public static let sample = RinksModel()
}

public struct RinksActions {
    public var add: () -> Void = {}
    public var rink: (Int) -> Void = { _ in }
    public var route: (Int) -> Void = { _ in }
    public var nav: (NavTab) -> Void = { _ in }
    public init() {}
}

public struct RinksScreen: View {
    let m: RinksModel, on: RinksActions
    public init(_ model: RinksModel, on: RinksActions = RinksActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            HStack(spacing: 0) {
                T("Rinks").grotesk(40, line: 44).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: on.add) { PlusIcon() }.buttonStyle(.rnd).accessibilityLabel(T("Add a rink"))
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            if !m.rinks.isEmpty {
                list("Rinks", "Best lap") {
                    ForEach(m.rinks.indices, id: \.self) { i in
                        let r = m.rinks[i]
                        Button { on.rink(i) } label: {
                            item(r.name, r.info, r.hasLine ? V(r.best) : T("Set line"), border: i > 0) {
                                Svg(44, 26, viewBox: CGRect(x: 0, y: 0, width: 40, height: 24),
                                    [.rect(2, 2, 36, 20, rx: 10, stroke: .muted, width: 3)]
                                    + (r.hasLine ? [.path("M24 17v7", stroke: .productData, width: 3)] : []))
                            }
                        }
                        .buttonStyle(.bare)
                    }
                }
            }
            if !m.routes.isEmpty {
                list("Routes and loops", "Best time") {
                    ForEach(m.routes.indices, id: \.self) { i in
                        let r = m.routes[i]
                        Button { on.route(i) } label: {
                            item(r.name, r.info, V(r.best), border: i > 0) {
                                Svg(44, 26, [.path("M4 22C12 20 10 10 20 12S32 14 40 4", stroke: .productData, width: 3, cap: .round)])
                            }
                        }
                        .buttonStyle(.bare)
                    }
                }
            }
            Button(action: on.add) { T("Add a rink") }.buttonStyle(.sec)
            T("On natural ice, check with the local ice club first. The app doesn’t measure ice.")
                .smLines().mut().padding(.horizontal, 4)
        } footer: {
            NavBar(active: .rinks, go: on.nav)
        }
    }

    private func list<C: View>(_ left: String, _ right: String, @ViewBuilder rows: () -> C) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                T(left).lbl()
                Spacer(minLength: 8)
                T(right).lbl()
            }
            .padding(.top, 12)
            rows()
        }
        .padding(.horizontal, 16).padding(.vertical, 4).card()
    }

    private func item<I: View>(_ name: String, _ info: String, _ value: Text, border: Bool, @ViewBuilder icon: () -> I) -> some View {
        HStack(spacing: 12) {
            icon()
            VStack(alignment: .leading, spacing: 2) {
                V(name).inter(16, 600)
                V(info).sm().mut()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            value.grotesk(16)
        }
        .row(border: border, minHeight: 68)
    }
}
