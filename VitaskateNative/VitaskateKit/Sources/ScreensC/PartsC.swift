import SwiftUI
import CoreText
import VitaskateUI

// Onderdelen die meerdere schermen van deze groep delen.

extension View {
    /// Lopende tekst van 16/24 over meer regels. De gedeelde `.inter(16, line: 24)` komt bij een tweede regel
    /// een punt te ruim uit; deze regelafstand zet de regels precies 24 uit elkaar.
    func body16() -> some View { lineSpacing(Spacing.body).inter(16, line: 24) }
    /// class "sm" over meer regels: precies 20 per regel.
    func smLines() -> some View { lineSpacing(Spacing.sm).sm() }
}

enum Spacing {
    static let body: CGFloat = 3.64
    static let sm: CGFloat = 2.56
}

/// De kop met de link terug (pijltje en naam van het vorige scherm) en eventueel een ronde knop rechts.
struct BackBar<Trailing: View>: View {
    let title: String
    let back: () -> Void
    let trailing: Trailing
    init(_ title: String, back: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.back = back; self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 0) {
            Button(action: back) {
                HStack(spacing: 4) {
                    Icon("m15 5-7 7 7 7", size: 20)
                    T(title).inter(16)
                }
                .foregroundStyle(.productText).frame(minHeight: 44)
            }
            .buttonStyle(.bare)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 44)
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 0, trailing: 16))
    }
}

extension BackBar where Trailing == EmptyView {
    init(_ title: String, back: @escaping () -> Void) { self.init(title, back: back) { EmptyView() } }
}

/// Het plusje in de ronde knop.
struct PlusIcon: View {
    var body: some View { Icon("M12 5v14M5 12h14", size: 20, width: 2.4) }
}

/// Rond vlak van 72 met een pictogram, een titel en een uitleg: het begin van een leeg scherm of een melding.
struct Notice<I: View>: View {
    let title: String, text: String
    let icon: I
    init(_ title: String, _ text: String, @ViewBuilder icon: () -> I) { self.title = title; self.text = text; self.icon = icon() }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            icon.foregroundStyle(.ink).frame(width: 72, height: 72).background(.raised, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                V(title).grotesk(28, line: 34).accessibilityAddTraits(.isHeader)
                V(text).body16().mut()
            }
        }
        .padding(EdgeInsets(top: 24, leading: 4, bottom: 12, trailing: 4))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Een leeg scherm met de balk onderin: titel boven, de melding met één knop in het midden van de ruimte.
struct EmptyScreen<I: View>: View {
    let heading: String, title: String, text: String, button: String
    let tab: NavTab
    let action: () -> Void, nav: (NavTab) -> Void
    @ViewBuilder let icon: () -> I

    var body: some View {
        VStack(spacing: 0) {
            T(heading).grotesk(40, line: 44).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
            VStack(spacing: 0) {
                Notice(title, text, icon: icon)
                Button(action: action) { T(button) }.buttonStyle(.pri).padding(.top, 12)
            }
            .padding(.bottom, 40).frame(maxHeight: .infinity)
            .padding(EdgeInsets(top: 16, leading: 32, bottom: 24, trailing: 32))
            NavBar(active: tab, go: nav)
        }
        .foregroundStyle(.ink).font(VSFont.inter(16))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.ground)
    }
}

/// "sec" in de maat van de hoofdknop: 52 hoog, letter 16.
struct SecLargeStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .inter(16, 600).foregroundStyle(.ink).multilineTextAlignment(.center)
            .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 52)
            .background(.raised, in: RoundedRectangle(cornerRadius: 12, style: .circular))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Het merkje van Quantivita met een regel tekst, onderaan een scherm.
struct QuantivitaLine: View {
    let text: Text
    private static let beat = "M10 32 L21 32 L26 21 L33 43 L38 32 L41 32 L49.700 49.700"
    var body: some View {
        HStack(spacing: 6) {
            Svg(16, 16, viewBox: CGRect(x: 0, y: 0, width: 64, height: 64), [
                .circle(32, 32, r: 25, stroke: .teal, width: 6.5),
                .path(Self.beat, stroke: .ground, width: 14, cap: .round, join: .round),
                .path(Self.beat, stroke: .ink, width: 6.5, cap: .round, join: .round),
                .circle(49.7, 49.7, r: 7.5, stroke: .ground, fill: .teal, width: 4),
            ])
            text.inter(12, 500)
        }
        .mut().frame(maxWidth: .infinity)
    }
}

/// Regel met een naam, een uitleg eronder en iets rechts. Gebruik `.row(...)` erop.
struct TitledRow<Trailing: View>: View {
    let title: Text, sub: Text?
    let trailing: Trailing
    init(_ title: Text, _ sub: Text? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.sub = sub; self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                title.inter(16, 600)
                if let sub { sub.sm().mut() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
    }
}

extension TitledRow where Trailing == EmptyView {
    init(_ title: Text, _ sub: Text? = nil) { self.init(title, sub) { EmptyView() } }
}

/// Wat nog werkt en wat niet zonder een toestemming: regels van 52 hoog in een kaart.
struct WorksCard: View {
    /// Vertaalsleutel en of het nog werkt.
    let rows: [(String, Bool)]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 12) {
                    T(rows[i].0).inter(16, 500).frame(maxWidth: .infinity, alignment: .leading)
                    T(rows[i].1 ? "Works" : "Off").sm(600).foregroundStyle(rows[i].1 ? Tok.success : Tok.muted)
                }
                .row(border: i > 0, minHeight: 52)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4).card()
    }
}

/// Scherm dat meldt dat een toestemming uit staat, met twee knoppen onderin.
struct PermissionScreen<I: View>: View {
    let title: String, text: String
    let rows: [(String, Bool)]
    let note: String?
    let second: String
    let back: () -> Void, openSettings: () -> Void, other: () -> Void
    @ViewBuilder let icon: () -> I

    var body: some View {
        Screen {
            BackBar("New session", back: back)
        } content: {
            Notice(L(title), L(text), icon: icon)
            WorksCard(rows: rows)
            if let note { T(note).smLines().mut().padding(.horizontal, 4) }
        } footer: {
            VStack(spacing: 8) {
                Button(action: openSettings) { T("Open iPhone Settings") }.buttonStyle(.pri)
                Button(action: other) { T(second) }.buttonStyle(SecLargeStyle())
            }
            .padding(EdgeInsets(top: 0, leading: 16, bottom: 24, trailing: 16))
        }
    }
}
