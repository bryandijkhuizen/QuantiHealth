import SwiftUI
import VitaskateUI

/// Eén getal met een naam erboven (class "v" met "u" in het ontwerp). `label` en `unit` zijn Engelse sleutels en worden vertaald.
public struct StatB {
    public var label: String, value: String, unit: String?
    /// Toont een hartje voor de naam.
    public var heart: Bool
    public init(_ label: String, _ value: String, _ unit: String? = nil, heart: Bool = false) {
        self.label = label; self.value = value; self.unit = unit; self.heart = heart
    }
}

enum PathB {
    static let back = "m15 5-7 7 7 7"
    static let forward = "m9 5 7 7-7 7"
    static let check = "m5 12.500 4.500 4.500L19 7.500"
    static let heart = "M12 20S4 15 4 9.500A4.200 4.200 0 0 1 12 7a4.200 4.200 0 0 1 8 2.500C20 15 12 20 12 20z"
    static let share = "M12 15V4M8 8l4-4 4 4M5 13v6h14v-6"
}

struct StatView: View {
    let s: StatB
    init(_ s: StatB) { self.s = s }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if s.heart {
                HStack(spacing: 4) { Icon(PathB.heart, size: 16); T(s.label).sm() }.mut()
            } else {
                T(s.label).sm().mut()
            }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                V(s.unit == nil ? s.value : s.value + " ").grotesk(24, line: 28)
                if let u = s.unit { T(u).inter(14, 600).mut() }
            }
            .lineLimit(1).fixedSize().frame(height: 28)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Raster met N even brede kolommen en 16 ruimte (display: grid; gap: 16px).
struct StatGrid: View {
    let items: [StatB], columns: Int
    init(_ items: [StatB], columns: Int) { self.items = items; self.columns = columns }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(0..<columns, id: \.self) { c in
                        Group {
                            if start + c < items.count { StatView(items[start + c]) } else { Color.clear.frame(height: 0) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

/// De regel bovenin met de link terug en eventueel een knop rechts.
struct BackBar<Trailing: View>: View {
    let title: String, back: () -> Void, trailing: Trailing
    init(_ title: String, back: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.back = back; self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 0) {
            Button(action: back) {
                HStack(spacing: 4) { Icon(PathB.back, size: 20); T(title).inter(16) }
                    .foregroundStyle(.productText).frame(minHeight: 44)
            }
            .buttonStyle(.bare)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 44).padding(EdgeInsets(top: 16, leading: 16, bottom: 0, trailing: 16))
    }
}
extension BackBar where Trailing == EmptyView {
    init(_ title: String, back: @escaping () -> Void) { self.init(title, back: back) { EmptyView() } }
}

/// Kop van een kaart (h2).
struct CardTitle: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View { T(key).grotesk(20, line: 26).accessibilityAddTraits(.isHeader) }
}

/// Rond pictogram met titel en uitleg, bovenaan de schermen na een sessie.
struct IntroB<I: View>: View {
    let title: String, text: String, icon: I
    /// `title` en `text` zijn al vertaald.
    init(title: String, text: String, @ViewBuilder icon: () -> I) { self.title = title; self.text = text; self.icon = icon() }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            icon.foregroundStyle(.ink).frame(width: 72, height: 72).background(.raised, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                V(title).grotesk(28, line: 34).accessibilityAddTraits(.isHeader)
                V(text).inter(16, line: 24).mut()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 24, leading: 4, bottom: 12, trailing: 4))
    }
}

/// class "sec" met min-height 52 en letter 16.
struct SecBigStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.inter(16, 600).foregroundStyle(.ink).multilineTextAlignment(.center)
            .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 52)
            .background(.raised, in: RoundedRectangle(cornerRadius: 12, style: .circular))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
/// Knop van alleen tekst in de kleur voor gevaar (Delete).
struct DangerTextStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.inter(16, 600).foregroundStyle(.danger)
            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
extension ButtonStyle where Self == SecBigStyle { static var secBig: SecBigStyle { SecBigStyle() } }
extension ButtonStyle where Self == DangerTextStyle { static var dangerText: DangerTextStyle { DangerTextStyle() } }

/// De knoppen die onderaan het scherm vastzitten (margin-top: auto in het ontwerp).
struct BottomButtons<C: View>: View {
    let spacing: CGFloat, content: C
    init(spacing: CGFloat = 8, @ViewBuilder _ content: () -> C) { self.spacing = spacing; self.content = content() }
    var body: some View {
        VStack(spacing: spacing) { content }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 24, trailing: 16))
    }
}

/// Tekst in een grafiek, zoals <text> in SVG: `y` is de grondlijn, `end` lijnt rechts uit op `x`.
struct ChartLabel: Identifiable {
    let id = UUID()
    var text: String, x: CGFloat, y: CGFloat, end = false
}

/// Een SVG-tekening met tekst erin.
struct ChartB: View {
    let w: CGFloat, h: CGFloat, els: [SvgEl], labels: [ChartLabel]
    var body: some View {
        ZStack(alignment: .topLeading) {
            Svg(w, h, els)
            ForEach(labels) { l in
                V(l.text).font(VSFont.inter(12)).foregroundStyle(.muted).lineLimit(1).fixedSize()
                    .alignmentGuide(.leading) { d in l.end ? d.width - l.x : -l.x }
                    .alignmentGuide(.top) { d in d[.firstTextBaseline] - l.y }
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
    }
}

func fmt1(_ v: Double) -> String { N1(v) }
func fmt0(_ v: Double) -> String { String(format: "%.0f", v) }

/// Groen vinkje aan het eind van een regel. In het ontwerp staat het op de grondlijn van een tekstregel,
/// daardoor anderhalve punt boven het midden.
struct RowCheck: View {
    var body: some View {
        Icon(PathB.check, size: 20, width: 2.4).foregroundStyle(.success).padding(.bottom, 3)
    }
}
