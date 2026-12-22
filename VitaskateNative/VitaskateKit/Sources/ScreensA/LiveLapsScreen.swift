import SwiftUI
import VitaskateUI

// Ontwerp: prototype/LiveLaps.dc.html, schermen/04-Counting-laps.png
public struct LiveLapsModel {
    public var place = "Elfstedenhal"
    /// Regel rechtsboven over de verbinding; leeg laat hem weg.
    public var watch = L("Watch connected")
    /// Nummer van de ronde die nu loopt.
    public var lap = "12"
    /// Tijd in de lopende ronde, in seconden.
    public var now = "31.4"
    /// Hoe ver je in deze ronde bent, 0...1 (tijd gedeeld door je gemiddelde ronde).
    public var progress = 0.674
    public var last = "46.6"
    /// Verschil met de ronde ervoor, met teken en eenheid, en de uitleg eronder.
    public var delta = "+0.4 s"
    public var deltaNote = L("slower than before")
    public var time = "9:04", km = "4.4", average = "46.6", heartRate = "152"
    public var paused = false
    public init() {}

    /// In het ontwerp staat de klok stil (de knop zegt "Resume").
    public static let sample: LiveLapsModel = { var m = LiveLapsModel(); m.paused = true; return m }()
}

public struct LiveLapsActions {
    public var addLap: () -> Void = {}
    public var pause: () -> Void = {}
    public var end: () -> Void = {}
    public init() {}
}

public struct LiveLapsScreen: View {
    let m: LiveLapsModel, on: LiveLapsActions
    public init(_ model: LiveLapsModel, on: LiveLapsActions = LiveLapsActions()) { m = model; self.on = on }

    public var body: some View {
        Screen(gap: 16, padding: EdgeInsets(top: 20, leading: 16, bottom: 16, trailing: 16)) {
            HStack(spacing: 0) {
                V(m.place).inter(16, 600)
                Spacer(minLength: 8)
                if !m.watch.isEmpty {
                    HStack(spacing: 6) {
                        Icon("M9 6V3h6v3M9 18v3h6v-3", size: 18, extra: [.rect(7, 6, 10, 12, rx: 3, stroke: .current)])
                        V(m.watch).sm()
                    }
                    .foregroundStyle(.muted)
                }
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            ZStack {
                Svg(358, 358 * 154 / 318, viewBox: CGRect(x: 0, y: 0, width: 318, height: 154), [
                    .path(rinkTrack, stroke: .raised, width: 13),
                    .path(rinkTrack, stroke: .productData, width: 13, cap: .round, trim: m.progress),
                    .path("M200 134V154", stroke: .ink, width: 3),
                ])
                VStack(spacing: 0) {
                    V(L("Lap %@", m.lap)).lbl()
                    V(m.now).grotesk(72, line: 76, em: -0.02)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 176).padding(.vertical, 8)
            .accessibilityElement(children: .combine)

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    T("Last lap, estimate").lbl().lineLimit(1).fixedSize()
                    V(m.last).grotesk(56, line: 60, em: -0.02)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    V(m.delta).grotesk(24, line: 28).foregroundStyle(.productText)
                    V(m.deltaNote).sm().mut().multilineTextAlignment(.trailing)
                }
                .padding(.bottom, 6)
            }
            .padding(20).card()

            StatGrid(columns: 2, stats: [
                Stat(T("Time"), m.time), Stat(T("Distance"), m.km, T("km")),
                Stat(T("Average lap"), m.average, T("s")), Stat(T("Heart rate"), m.heartRate, T("bpm"), icon: Stat.heart),
            ])
            .padding(20).card()
        } footer: {
            VStack(spacing: 16) {
                HStack(spacing: 8) {
                    Button(action: on.addLap) { T("Lap") }.buttonStyle(BtnStyle())
                    Button(action: on.pause) { T(m.paused ? "Resume" : "Pause") }.buttonStyle(BtnStyle(primary: true))
                    Button(action: on.end) { T("End") }.buttonStyle(BtnStyle())
                }
                T("Tap Lap only if the app missed one").sm().mut()
            }
            .padding(EdgeInsets(top: 0, leading: 16, bottom: 24, trailing: 16))
        }
    }
}
