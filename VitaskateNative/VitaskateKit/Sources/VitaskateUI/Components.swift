import SwiftUI

/// Vertaalde tekst met ingevulde waarden: L("of %@ km", "400").
public func L(_ key: String, _ args: CVarArg...) -> String {
    let format = NSLocalizedString(key, bundle: .module, comment: "")
    return args.isEmpty ? format : String(format: format, arguments: args)
}

/// Een getal met één cijfer achter de komma, in de taal van de app: 42.8 in het Engels, 42,8 in het Nederlands.
public func N1(_ v: Double) -> String {
    v.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(vsLocale))
}
/// De taal waarin de teksten van de app getoond worden.
public let vsLocale = Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en")

public extension View {
    /// class "card": vlak met ronde hoeken over de volle breedte. Zet de padding er zelf vóór.
    func card(radius: CGFloat = 16, fill: Tok = .surface) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .circular))
    }

    /// class "row": regel van minstens 60 hoog met een lijn erboven. Gebruik op een HStack(spacing: 12).
    func row(border: Bool = true, minHeight: CGFloat = 60) -> some View {
        padding(.vertical, 8).padding(.top, border ? 1 : 0)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .overlay(alignment: .top) { if border { Rectangle().fill(.line).frame(height: 1) } }
            .contentShape(Rectangle())
    }

    /// Lijn van 1 punt aan één kant (border-top, border-bottom, ...).
    func hairline(_ edge: Alignment = .top, _ tok: Tok = .line, width: CGFloat = 1) -> some View {
        overlay(alignment: edge) {
            if edge == .leading || edge == .trailing { Rectangle().fill(tok).frame(width: width) }
            else { Rectangle().fill(tok).frame(height: width) }
        }
    }

    /// Rand rondom met ronde hoeken (border + border-radius).
    func outline(_ tok: Tok = .line, radius: CGFloat, width: CGFloat = 1) -> some View {
        overlay { RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(tok, lineWidth: width) }
    }
}

/// class "pri": de hoofdknop. `Button { } label: { T("Start") }.buttonStyle(.pri)`
public struct PriStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.label }
            .inter(16, 600).foregroundStyle(.onProduct).multilineTextAlignment(.center)
            .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 52)
            .background(.product, in: RoundedRectangle(cornerRadius: 12, style: .circular))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// class "sec": de tweede knop.
public struct SecStyle: ButtonStyle {
    var wide = true
    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.label }
            .inter(14, 600).foregroundStyle(.ink).multilineTextAlignment(.center)
            .padding(.horizontal, 16).frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
            .background(.raised, in: RoundedRectangle(cornerRadius: 12, style: .circular))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// class "rnd": ronde knop van 44 met een pictogram.
public struct RndStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.ink).frame(width: 44, height: 44)
            .background(.raised, in: Circle()).opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Knop zonder eigen opmaak, voor kaarten en regels die je kunt aantikken (de <a> in het ontwerp).
public struct BareStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.7 : 1)
    }
}

public extension ButtonStyle where Self == PriStyle { static var pri: PriStyle { PriStyle() } }
public extension ButtonStyle where Self == SecStyle {
    static var sec: SecStyle { SecStyle() }
    /// "sec" die niet de volle breedte neemt.
    static var secInline: SecStyle { SecStyle(wide: false) }
}
public extension ButtonStyle where Self == RndStyle { static var rnd: RndStyle { RndStyle() } }
public extension ButtonStyle where Self == BareStyle { static var bare: BareStyle { BareStyle() } }

/// class "seg": keuze tussen een paar opties. De teksten zijn al vertaald.
public struct Seg: View {
    let options: [String]
    @Binding var selection: Int
    let label: String
    public init(_ options: [String], selection: Binding<Int>, label: String = "") {
        self.options = options; _selection = selection; self.label = label
    }
    public var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { i in
                Button { selection = i } label: {
                    V(options[i]).inter(14, 600).foregroundStyle(i == selection ? Tok.ink : Tok.muted)
                        .lineLimit(1).padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 44)
                        .background(i == selection ? Tok.ground : Tok.clear, in: RoundedRectangle(cornerRadius: 8, style: .circular))
                }
                .buttonStyle(.bare)
                .accessibilityAddTraits(i == selection ? .isSelected : [])
            }
        }
        .padding(4).background(.raised, in: RoundedRectangle(cornerRadius: 12, style: .circular))
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

/// De vijf plekken in de balk onderin.
public enum NavTab: Hashable, Sendable { case skate, sessions, start, progress, rinks }

/// class "nav": de balk onderin.
public struct NavBar: View {
    let active: NavTab?
    let go: (NavTab) -> Void
    public init(active: NavTab?, go: @escaping (NavTab) -> Void = { _ in }) { self.active = active; self.go = go }

    public var body: some View {
        HStack(spacing: 0) {
            tab(.skate, "Skate") { Svg(22, 22, viewBox: box, [.rect(2, 6, 20, 12, rx: 6, stroke: .current), .path("M14 15v6", stroke: .current, cap: .round)]) }
            tab(.sessions, "Sessions") { Icon("M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01", join: .miter) }
            Button { go(.start) } label: {
                Icon("M7 4.500v15l13-7.500z", filled: true).foregroundStyle(.onProduct)
                    .frame(width: 52, height: 52).background(.product, in: Circle())
            }
            .buttonStyle(.bare).frame(maxWidth: .infinity).accessibilityLabel(T("Start a session"))
            tab(.progress, "Progress") { Icon("M3 17l6-6 4 4 8-9M15 6h6v6") }
            tab(.rinks, "Rinks") { Icon("M12 21s7-6.200 7-11.500a7 7 0 0 0-14 0C5 14.800 12 21 12 21z", extra: [.circle(12, 9.5, r: 2.5, stroke: .current)]) }
        }
        .padding(.horizontal, 8).frame(height: 68)
        .background(.surface, in: Capsule()).overlay { Capsule().strokeBorder(.line, lineWidth: 1) }
        .padding(.horizontal, 16).padding(.bottom, 20)
    }

    private var box: CGRect { CGRect(x: 0, y: 0, width: 24, height: 24) }

    private func tab<I: View>(_ t: NavTab, _ title: String, @ViewBuilder icon: () -> I) -> some View {
        Button { go(t) } label: {
            VStack(spacing: 4) { icon(); T(title).inter(12, active == t ? 600 : 500).lineLimit(1) }
                .foregroundStyle(active == t ? Tok.productText : Tok.muted)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.bare).accessibilityAddTraits(active == t ? .isSelected : [])
    }
}

/// class "scr" met "bod": de opbouw van elk scherm. Kop boven, inhoud in het midden, voet (meestal de balk) onderin.
/// In de app scrolt de inhoud; als afbeelding (vsStatic) staat alles onder elkaar zoals in het ontwerp.
public struct Screen<Header: View, Content: View, Footer: View>: View {
    let gap: CGFloat, padding: EdgeInsets
    let header: Header, content: Content, footer: Footer
    @Environment(\.vsStatic) private var isStatic

    /// `gap` en `padding` zijn die van class "bod": 12 en 16/16/24.
    public init(gap: CGFloat = 12, padding: EdgeInsets = EdgeInsets(top: 16, leading: 16, bottom: 24, trailing: 16),
                @ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.gap = gap; self.padding = padding
        self.header = header(); self.content = content(); self.footer = footer()
    }

    public var body: some View {
        Group {
            if isStatic {
                VStack(spacing: 0) { top.frame(maxHeight: .infinity, alignment: .top); footer }
            } else if Footer.self == EmptyView.self {
                // Zonder voet geen inzet: een lege voet met achtergrond zou het hele scherm bedekken.
                ScrollView { top }.scrollIndicators(.hidden)
            } else {
                ScrollView { top }.scrollIndicators(.hidden)
                    .safeAreaInset(edge: .bottom, spacing: 0) { footer.fixedSize(horizontal: false, vertical: true).background(.ground) }
            }
        }
        .foregroundStyle(.ink).font(VSFont.inter(16))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.ground)
    }

    private var top: some View {
        VStack(spacing: 0) {
            header.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: gap) { content }
                .frame(maxWidth: .infinity, alignment: .leading).padding(padding)
        }
    }
}

public extension Screen where Footer == EmptyView {
    init(gap: CGFloat = 12, padding: EdgeInsets = EdgeInsets(top: 16, leading: 16, bottom: 24, trailing: 16),
         @ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.init(gap: gap, padding: padding, header: header, content: content, footer: { EmptyView() })
    }
}

/// De ovale baan met de finishlijn: het kleine pictogram bij een baan (40 bij 24).
public struct RinkIcon: View {
    public init() {}
    public var body: some View {
        Svg(40, 24, [.rect(2, 2, 36, 20, rx: 10, stroke: .muted, width: 3), .path("M24 17v7", stroke: .productData, width: 3)])
    }
}

/// Pijltje naar rechts aan het eind van een regel.
public struct Chevron: View {
    public init() {}
    public var body: some View { Icon("m9 5 7 7-7 7", size: 18).foregroundStyle(.muted) }
}

/// Eén scherm in de lijst die naast het ontwerp wordt gelegd. `id` is de naam van de afbeelding in ontwerp/schermen.
public struct CatalogEntry {
    public let id: String
    public let folder: String?
    public let view: AnyView
    /// `folder` alleen invullen als de afbeelding niet in donker/licht staat (bijvoorbeeld "watch").
    public init<V: View>(_ id: String, folder: String? = nil, _ view: V) { self.id = id; self.folder = folder; self.view = AnyView(view) }
}
