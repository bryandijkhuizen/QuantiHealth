import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Progress.dc.html, schermen/10-Progress.png
public struct ProgressModel {
    public struct Record {
        public var name: String, sub: String, value: String, isNew: Bool
        public init(_ name: String, _ sub: String, _ value: String, isNew: Bool = false) {
            self.name = name; self.sub = sub; self.value = value; self.isNew = isNew
        }
    }
    /// 0 = ijs, 1 = inline
    public var sport = 0
    /// Kop van de grafiek (Engelse sleutel).
    public var heading = "Average lap"
    public var range = "Last 8 sessions"
    public var value = "46.2"
    public var note = "s, 3.4 s faster than in October"
    /// Eén waarde per sessie, oudste eerst.
    public var values: [Double] = [49.6, 49.1, 48.7, 48.8, 48.4, 46.9, 47.2, 46.2]
    /// De lijnen in de grafiek van boven naar beneden. Bij rondetijden staat de kleinste waarde boven (sneller is hoger).
    public var ticks: [Double] = [46, 48, 50]
    public var from = "Oct", to = "Today"
    public var records = [
        Record("1 lap", "400 m, today, estimate", "43.8", isNew: true),
        Record("5 laps", "2,000 m, 13 Dec, estimate", "3:43.5"),
        Record("10 laps", "4,000 m, 13 Dec, estimate", "7:35.0"),
        Record("25 laps", "10,000 m, today, estimate", "19:15.0", isNew: true),
    ]
    public init() {}

    public static let sample = ProgressModel()
    public static let sampleInline: ProgressModel = {
        var m = ProgressModel()
        m.sport = 1; m.heading = "Average speed"; m.range = "Last 8 tours"; m.value = "21.6"; m.note = "km/h, 2.2 faster than in July"
        m.values = [19.4, 19.9, 20.2, 20.0, 20.8, 20.9, 22.4, 21.6]; m.ticks = [22, 20, 18]; m.from = "Jul"; m.to = "27 Sep"
        m.records = [Record("Fastest 5 km", "23 Sep", "13:02"), Record("Fastest 10 km", "23 Sep", "26:31"),
                     Record("Fastest 20 km", "27 Sep", "55:36"), Record("Longest tour", "30 Aug", "38.2 km")]
        return m
    }()
}

public struct ProgressActions {
    public var pickSport: (Int) -> Void = { _ in }
    public var nav: (NavTab) -> Void = { _ in }
    public init() {}
}

public struct ProgressScreen: View {
    let m: ProgressModel, on: ProgressActions
    public init(_ model: ProgressModel, on: ProgressActions = ProgressActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            T("Progress").grotesk(40, line: 44).accessibilityAddTraits(.isHeader)
                .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            Seg([L("Ice"), L("Inline")], selection: Binding(get: { m.sport }, set: on.pickSport), label: L("Discipline"))

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    CardTitle(m.heading)
                    Spacer(minLength: 0)
                    V(m.range).sm().mut()
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    V(m.value).grotesk(40, line: 44)
                    V(m.note).sm().mut()
                }
                chart
            }
            .padding(16).card()

            VStack(alignment: .leading, spacing: 0) {
                CardTitle("Records").padding(EdgeInsets(top: 12, leading: 0, bottom: 8, trailing: 0))
                ForEach(m.records.indices, id: \.self) { i in
                    let r = m.records[i]
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            V(r.name).inter(16, 600)
                            V(r.sub).sm().mut()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if r.isNew { T("New").sm(600).foregroundStyle(.success) }
                        V(r.value).grotesk(20).frame(minWidth: 76, alignment: .trailing)
                    }
                    .row()
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 16).card()

            T("Longer trends and recovery are in Quantivita.").sm().mut().padding(.horizontal, 4)
        } footer: {
            NavBar(active: .progress, go: on.nav)
        }
    }

    // De grafiek is 326 bij 164: de bovenste lijn staat op y = 38 en de onderste op 134; de punten lopen van x = 44 tot 317.
    private var chart: some View {
        let n = m.values.count
        let top = m.ticks.first ?? 0, span = (m.ticks.last ?? 1) - top
        func y(_ v: Double) -> CGFloat { 38 + CGFloat(span == 0 ? 0 : (v - top) / span) * 96 }
        let pts = m.values.indices.map { CGPoint(x: 44 + (n > 1 ? 273 * CGFloat($0) / CGFloat(n - 1) : 0), y: y(m.values[$0])) }
        var els: [SvgEl] = m.ticks.map { .line(34, y($0), 326, y($0), stroke: .line, width: 1) }
        els.append(.polyline(pts, stroke: .productData, width: 2.5, join: .round))
        els += pts.indices.map { .circle(pts[$0].x, pts[$0].y, r: $0 == n - 1 ? 6 : 4, fill: .productData) }
        var labels = m.ticks.map { ChartLabel(text: fmt0($0), x: 0, y: y($0) + 4) }
        labels.append(ChartLabel(text: m.from, x: 34, y: 160))
        labels.append(ChartLabel(text: m.to, x: 326, y: 160, end: true))
        return ChartB(w: 326, h: 164, els: els, labels: labels)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(V(L("%@ per session, from %@ to %@", L(m.heading), fmt1(m.values.first ?? 0), fmt1(m.values.last ?? 0))))
    }
}
