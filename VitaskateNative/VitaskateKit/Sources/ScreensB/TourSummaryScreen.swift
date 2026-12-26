import SwiftUI
import VitaskateUI

// Ontwerp: prototype/TourSummary.dc.html, schermen/08-Session-long-stretch.png
public struct TourSummaryModel {
    public struct Split {
        public var name: String, time: String, speed: String
        public init(_ name: String, _ time: String, _ speed: String) { self.name = name; self.time = time; self.speed = speed }
    }
    public var title = "Leeuwarden – Dokkum"
    public var subtitle = "Inline, Sun 27 Sep, 10:14 to 11:29"
    /// De route als SVG-pad in een vlak van 326 bij 220 (het middelste stuk van 200 hoog is zichtbaar).
    public var route = "M34 188C52 150 60 128 96 122S150 128 176 104 214 74 246 62 280 44 292 30"
    public var routeStart = CGPoint(x: 34, y: 188), routeEnd = CGPoint(x: 292, y: 30)
    public var stats = [StatB("Distance", "24.6", "km"), StatB("Moving", "1:08:20"), StatB("Average", "21.6", "km/h")]
    public var top = "28.4"
    /// Snelheid in km/h op gelijke afstanden over de route.
    public var speeds: [Double] = [17.0, 21.0, 22.5, 23.0, 21.8, 22.4, 21.0, 20.5, 22.0, 21.6, 20.2, 19.6, 21.2, 22.4, 23.6, 24.1, 28.4, 23.0, 21.4, 22.2, 21.8, 20.8, 22.0, 21.5, 18.5]
    /// De lijnen in de grafiek, van onder naar boven, in km/h.
    public var ticks: [Double] = [10, 20, 30]
    public var distance = "24.6"
    public var splits = [Split("0 – 5 km", "13:40", "22.0"), Split("5 – 10 km", "13:58", "21.5"), Split("10 – 15 km", "14:22", "20.9"),
                         Split("15 – 20 km", "13:36", "22.1"), Split("20 – 24.6 km", "12:44", "21.7")]
    public var extras = [StatB("Stops", "2, 6:40", "min"), StatB("Heart rate", "148", "bpm", heart: true),
                         StatB("Wind", "SW 14", "km/h"), StatB("Climbed", "18", "m")]
    /// De regel over Strava; nil zonder koppeling, zoals in het ontwerp.
    public var strava: (note: String, done: Bool)?
    public init() {}

    public static let sample = TourSummaryModel()
}

public struct TourSummaryActions {
    public var back: () -> Void = {}
    public var share: () -> Void = {}
    public var saveRoute: () -> Void = {}
    public var strava: () -> Void = {}
    public init() {}
}

public struct TourSummaryScreen: View {
    let m: TourSummaryModel, on: TourSummaryActions
    public init(_ model: TourSummaryModel, on: TourSummaryActions = TourSummaryActions()) { m = model; self.on = on }

    static let road = Tok(dark: 0x2A3442, light: 0xC3C9BA)
    static let water = Tok(dark: 0x243348, light: 0xB9CDD3)

    public var body: some View {
        Screen {
            VStack(alignment: .leading, spacing: 0) {
                BackBar("Sessions", back: on.back) {
                    Button(action: on.share) { Icon(PathB.share, size: 20) }.buttonStyle(.rnd).accessibilityLabel(T("Share"))
                }
                VStack(alignment: .leading, spacing: 4) {
                    V(m.title).grotesk(28, line: 34).accessibilityAddTraits(.isHeader)
                    V(m.subtitle).sm().mut()
                }
                .padding(EdgeInsets(top: 4, leading: 20, bottom: 0, trailing: 20))
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                // De kaart zelf is in het ontwerp een tekening; alleen de route en de twee punten komen uit het model.
                Svg(326, 200, viewBox: CGRect(x: 0, y: 10, width: 326, height: 200), [
                    .path("M-10 60 90 80 200 40 340 70M-10 170 80 150 190 190 340 150M70-10 95 80 80 230M230-10 215 100 250 230", stroke: Self.road, width: 5),
                    .path("M-10 120C60 100 90 140 150 118S260 70 340 105", stroke: Self.water, width: 16),
                    .path(m.route, stroke: .productData, width: 5, cap: .round, join: .round),
                    .circle(m.routeStart.x, m.routeStart.y, r: 6, fill: .ink),
                    .circle(m.routeEnd.x, m.routeEnd.y, r: 6, fill: .ink),
                ])
                .frame(maxWidth: .infinity).frame(height: 200)
                .background(.raised).clipShape(RoundedRectangle(cornerRadius: 12, style: .circular))
                .accessibilityElement(children: .ignore).accessibilityLabel(T("Route on a map"))
                StatGrid(m.stats, columns: 3)
            }
            .padding(16).card()

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    CardTitle("Speed")
                    Spacer(minLength: 0)
                    V(L("Top %@ km/h", m.top)).sm().mut()
                }
                speedChart
            }
            .padding(16).card()

            VStack(alignment: .leading, spacing: 0) {
                CardTitle("Per 5 km").padding(EdgeInsets(top: 12, leading: 0, bottom: 4, trailing: 0))
                ForEach(m.splits.indices, id: \.self) { i in
                    let s = m.splits[i]
                    HStack(spacing: 12) {
                        V(s.name).inter(16).frame(maxWidth: .infinity, alignment: .leading)
                        V(s.time).grotesk(16)
                        V(L("%@ km/h", s.speed)).sm().mut().frame(width: 76, alignment: .trailing)
                    }
                    .row(minHeight: 48)
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 16).card()

            StatGrid(m.extras, columns: 2).padding(16).card()

            if let s = m.strava {
                StravaRow(note: s.note, done: s.done, action: on.strava).row(border: false).padding(.vertical, 4).padding(.horizontal, 16).card()
            }

            Button(action: on.saveRoute) { T("Save as route") }.buttonStyle(.sec)
        }
    }

    // De grafiek is 326 bij 146: de onderste lijn staat op y = 120 en de bovenste op 8; de punten lopen van x = 30 tot 322,8.
    private var speedChart: some View {
        let n = m.speeds.count
        let low = m.ticks.first ?? 0, span = max(0.001, (m.ticks.last ?? 1) - low)
        func y(_ v: Double) -> CGFloat { 120 - CGFloat((v - low) / span) * 112 }
        var els: [SvgEl] = m.ticks.map { .line(28, y($0), 326, y($0), stroke: .line, width: 1) }
        els.append(.polyline(m.speeds.indices.map { CGPoint(x: 30 + (n > 1 ? 292.8 * CGFloat($0) / CGFloat(n - 1) : 0), y: y(m.speeds[$0])) },
                             stroke: .productData, width: 2.5, join: .round))
        var labels = m.ticks.map { ChartLabel(text: fmt0($0), x: 0, y: max(14, y($0) + 4)) }
        labels.append(ChartLabel(text: L("%@ km", "0"), x: 28, y: 142))
        labels.append(ChartLabel(text: L("%@ km", m.distance), x: 326, y: 142, end: true))
        return ChartB(w: 326, h: 146, els: els, labels: labels)
            .accessibilityElement(children: .ignore).accessibilityLabel(T("Speed over the route"))
    }
}
