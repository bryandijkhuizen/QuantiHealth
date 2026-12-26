import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Summary.dc.html, schermen/05-Session-laps.png
public struct SummaryModel {
    public var title = "25 laps"
    public var subtitle = "Elfstedenhal, Tue 22 Dec, 20:05 to 20:26"
    public var stats = [StatB("Distance", "10.0", "km"), StatB("Time", "19:15"), StatB("Best lap", "43.8", "s")]
    /// Regel met het vinkje; nil als er geen record is.
    public var records: String? = "Two personal records: best lap and 25 laps"
    /// Waar als de rondetijden geschat zijn (overdekte baan): toont de link naar de uitleg.
    public var estimated = true
    /// Rondetijden in seconden, in volgorde.
    public var lapTimes: [Double] = [48.9, 46.8, 46.1, 46.3, 45.9, 46.4, 46.0, 46.7, 46.5, 46.2, 46.6, 46.1, 45.9, 46.2, 46.2, 45.8, 45.1, 43.8, 46.5, 46.8, 46.7, 46.4, 46.6, 46.0, 44.5]
    /// De ronde die in de grafiek is aangewezen (vanaf 0).
    public var selected = 17
    public var averageLap = 46.2
    /// De lijnen in de grafiek, van boven naar beneden, in seconden. Sneller staat hoger.
    public var ticks: [Double] = [44, 46, 48]
    public var rhythm = [StatB("Average lap", "46.2", "s"), StatB("Average speed", "31.2", "km/h"),
                         StatB("Strokes per lap", "38"), StatB("Heart rate", "156", "bpm", heart: true)]
    /// Uitleg onder Rhythm (Engelse sleutel); nil om weg te laten.
    public var rhythmNote: String? = "Strokes were counted by your iPhone in your back pocket. Hands on your back means your Watch can’t see them."
    /// Wat er bij "Check your laps" staat; nil als er niets te controleren valt.
    public var checkNote: String? = "Lap 14 was twice as long, we split it"
    public var gear: String? = "Clap skates"
    public var gearNote = "72 km since sharpening"
    public var savedToHealth = true
    public var inQuantivita = true
    /// De regel over Strava: wat er staat, en of de sessie er al is. Nil zonder koppeling, zoals in het ontwerp.
    public var strava: (note: String, done: Bool)?
    public init() {}

    public static let sample = SummaryModel()

    var fastest: Int { lapTimes.indices.min { lapTimes[$0] < lapTimes[$1] } ?? 0 }
    /// Wat er achter de aangewezen ronde staat.
    var word: String {
        guard lapTimes.indices.contains(selected) else { return "" }
        if selected == fastest { return L("Your fastest") }
        let d = lapTimes[selected] - averageLap
        if abs(d) < 0.05 { return L("Right on average") }
        return d < 0 ? L("%@ s under average", fmt1(-d)) : L("%@ s over average", fmt1(d))
    }
}

public struct SummaryActions {
    public var back: () -> Void = {}
    public var share: () -> Void = {}
    public var estimate: () -> Void = {}
    /// Een andere ronde aanwijzen (vanaf 0).
    public var pickLap: (Int) -> Void = { _ in }
    public var checkLaps: () -> Void = {}
    public var gear: () -> Void = {}
    public var strava: () -> Void = {}
    public init() {}
}

public struct SummaryScreen: View {
    let m: SummaryModel, on: SummaryActions
    public init(_ model: SummaryModel, on: SummaryActions = SummaryActions()) { m = model; self.on = on }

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
            VStack(alignment: .leading, spacing: 16) {
                StatGrid(m.stats, columns: 3)
                if let r = m.records {
                    HStack(spacing: 8) { Icon(PathB.check, size: 18, width: 2.4); V(r).sm(600) }
                        .foregroundStyle(.success)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 13).hairline(.top)
                }
                if m.estimated {
                    Button(action: on.estimate) {
                        HStack(spacing: 0) {
                            T("Indoor lap times are an estimate").inter(14, 600)
                            Spacer(minLength: 8)
                            Icon(PathB.forward, size: 18)
                        }
                        .foregroundStyle(.ink).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44)
                        .background(.raised, in: RoundedRectangle(cornerRadius: 12, style: .circular))
                    }
                    .buttonStyle(.bare)
                }
            }
            .padding(20).card()

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    CardTitle("Every lap")
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Button { on.pickLap(max(0, m.selected - 1)) } label: { Icon(PathB.back, size: 18) }
                            .buttonStyle(.rnd).accessibilityLabel(T("Previous lap"))
                        Button { on.pickLap(min(m.lapTimes.count - 1, m.selected + 1)) } label: { Icon(PathB.forward, size: 18) }
                            .buttonStyle(.rnd).accessibilityLabel(T("Next lap"))
                    }
                }
                if m.lapTimes.indices.contains(m.selected) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        V(fmt1(m.lapTimes[m.selected])).grotesk(40, line: 44)
                        V(L("s, lap %@. %@", "\(m.selected + 1)", m.word)).sm().mut()
                    }
                }
                lapChart
            }
            .padding(16).card()

            VStack(alignment: .leading, spacing: 12) {
                CardTitle("Rhythm")
                StatGrid(m.rhythm, columns: 2)
                if let n = m.rhythmNote { T(n).sm().mut() }
            }
            .padding(16).card()

            VStack(spacing: 0) {
                let rows = statusRows
                ForEach(rows.indices, id: \.self) { i in rows[i].row(border: i > 0) }
            }
            .padding(.vertical, 4).padding(.horizontal, 16).card()
        }
    }

    // De grafiek is 326 bij 176: ronde k staat op x = 34 + 288·k/(n−1), de bovenste lijn op y = 34 en de onderste op 114.
    private var lapChart: some View {
        let n = m.lapTimes.count
        let top = m.ticks.first ?? 0, span = max(0.001, (m.ticks.last ?? 1) - top)
        func x(_ k: Int) -> CGFloat { 34 + (n > 1 ? 288 * CGFloat(k) / CGFloat(n - 1) : 144) }
        func y(_ s: Double) -> CGFloat { 34 + CGFloat((s - top) / span) * 80 }
        var els: [SvgEl] = m.ticks.map { .line(30, y($0), 326, y($0), stroke: .line, width: 1) }
        els.append(.polyline(m.lapTimes.indices.map { CGPoint(x: x($0), y: y(m.lapTimes[$0])) }, stroke: .productData, width: 2.5, join: .round))
        if m.lapTimes.indices.contains(m.selected) {
            let sx = x(m.selected)
            els.append(.line(sx, 6, sx, 158, stroke: .ink, width: 1.5))
            els.append(.circle(sx, y(m.lapTimes[m.selected]), r: 7, stroke: .surface, fill: .productData, width: 3))
        }
        var labels = m.ticks.map { ChartLabel(text: L("%@ s", fmt0($0)), x: 0, y: y($0) + 4) }
        labels.append(ChartLabel(text: L("Lap %@", "1"), x: 30, y: 174))
        labels.append(ChartLabel(text: L("Lap %@", "\(n)"), x: 326, y: 174, end: true))
        return ChartB(w: 326, h: 176, els: els, labels: labels)
            .accessibilityElement(children: .ignore).accessibilityLabel(T("Lap times, faster is higher"))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(m.lapTimes.indices, id: \.self) { k in
                        Button { on.pickLap(k) } label: { Color.clear }
                            .buttonStyle(.bare)
                            .accessibilityLabel(V(L("Lap %@, %@ seconds", "\(k + 1)", fmt1(m.lapTimes[k]))))
                    }
                }
                .frame(width: 298, height: 160).padding(.leading, 28)
            }
    }

    private var statusRows: [AnyView] {
        var rows: [AnyView] = []
        if let note = m.checkNote {
            rows.append(AnyView(Button(action: on.checkLaps) { linkRow(T("Check your laps"), note) }.buttonStyle(.bare)))
        }
        if let g = m.gear {
            rows.append(AnyView(Button(action: on.gear) { linkRow(V(g), m.gearNote) }.buttonStyle(.bare)))
        }
        if m.savedToHealth {
            rows.append(AnyView(HStack(spacing: 12) {
                T("Saved to Apple Health").inter(16, 600).frame(maxWidth: .infinity, alignment: .leading)
                RowCheck()
            }))
        }
        if m.inQuantivita {
            rows.append(AnyView(HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    T("Available in Quantivita").inter(16, 600)
                    T("With laps, heart rate and distance").sm().mut()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RowCheck()
            }))
        }
        if let s = m.strava { rows.append(AnyView(StravaRow(note: s.note, done: s.done, action: on.strava))) }
        return rows
    }

    private func linkRow(_ title: Text, _ note: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                title.inter(16, 600)
                V(note).sm().mut()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Icon(PathB.forward, size: 18)
        }
    }
}

/// De regel over Strava onder een sessie: tik om te sturen, of om de activiteit te openen.
struct StravaRow: View {
    var note: String, done: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    T("Strava").inter(16, 600)
                    V(note).sm().mut()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if done { RowCheck() } else { Icon(PathB.forward, size: 18) }
            }
        }
        .buttonStyle(.bare)
    }
}
