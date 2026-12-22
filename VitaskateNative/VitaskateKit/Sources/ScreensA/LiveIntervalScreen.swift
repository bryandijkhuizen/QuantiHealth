import SwiftUI
import VitaskateUI

// Ontwerp: prototype/LiveInterval.dc.html, schermen/20-Intervals.png
public struct LiveIntervalModel {
    public var title = L("%@ × %@ laps", "6", "4")
    public var place = "Elfstedenhal"
    /// Aantal herhalingen, en de hoeveelste nu loopt (vanaf 1).
    public var repeats = 6, current = 3
    /// Waar in de rustige ronden tussen twee herhalingen: het grote vlak is dan niet roze en de lopende herhaling telt als gedaan.
    public var easy = false
    public var phase = L("Hard, lap %@ of %@", "2", "4")
    /// Tijd in de lopende ronde, in seconden.
    public var now = "22.7"
    public var note = L("Last lap %@, repeat %@ of %@", "42.9", "3", "6")
    public var repeatTime = "1:05.6", average = "42.9", km = "5.2", heartRate = "168"
    /// Wat hierna komt.
    public var next = L("After this: %@ easy laps.", "2")
    public var paused = false
    public init() {}

    public static let sample = LiveIntervalModel()
}

public struct LiveIntervalActions {
    public var skip: () -> Void = {}
    public var pause: () -> Void = {}
    public var end: () -> Void = {}
    public init() {}
}

public struct LiveIntervalScreen: View {
    let m: LiveIntervalModel, on: LiveIntervalActions
    public init(_ model: LiveIntervalModel, on: LiveIntervalActions = LiveIntervalActions()) { m = model; self.on = on }

    public var body: some View {
        Screen(gap: 16, padding: EdgeInsets(top: 20, leading: 16, bottom: 16, trailing: 16)) {
            HStack(spacing: 0) {
                V(m.title).inter(16, 600)
                Spacer(minLength: 8)
                V(m.place).sm().mut()
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            HStack(spacing: 6) {
                ForEach(1...max(1, m.repeats), id: \.self) { i in
                    Capsule().fill(i < m.current || (i == m.current && m.easy) ? Tok.productData : i == m.current ? Tok.ink : Tok.raised)
                        .frame(height: 10).frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement().accessibilityLabel(V(L("Repeat %@ of %@", "\(m.current)", "\(m.repeats)")))

            VStack(alignment: .leading, spacing: 4) {
                V(m.phase).inter(20, 600, line: 26)
                V(m.now).grotesk(96, line: 100, em: -0.03)
                V(m.note).inter(16, 500, line: 24)
            }
            .foregroundStyle(m.easy ? Tok.ink : Tok.onProduct)
            .padding(.vertical, 24).padding(.horizontal, 20)
            .card(fill: m.easy ? .surface : .product)
            .accessibilityElement(children: .combine)

            StatGrid(columns: 2, stats: [
                Stat(T("This repeat"), m.repeatTime), Stat(T("Average lap"), m.average, T("s")),
                Stat(T("Total"), m.km, T("km")), Stat(T("Heart rate"), m.heartRate, T("bpm"), icon: Stat.heart),
            ])
            .padding(20).card()

            V(m.next).sm().mut().padding(.horizontal, 4)
        } footer: {
            HStack(spacing: 8) {
                Button(action: on.skip) { T("Skip") }.buttonStyle(BtnStyle())
                Button(action: on.pause) { T(m.paused ? "Resume" : "Pause") }.buttonStyle(BtnStyle(primary: true))
                Button(action: on.end) { T("End") }.buttonStyle(BtnStyle())
            }
            .padding(EdgeInsets(top: 0, leading: 16, bottom: 24, trailing: 16))
        }
    }
}
