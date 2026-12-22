import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchLapDone.dc.html, schermen/watch/W3-Lap-done.png
public struct WatchLapDoneModel {
    /// Nummer van de ronde die net klaar is.
    public var lap = "12"
    /// De rondetijd in seconden.
    public var time = "46.1"
    /// Verschil met de ronde ervoor in seconden, zonder teken. Leeg = geen regel.
    public var difference = "0.5"
    public var faster = true
    public init() {}
    public static let sample = WatchLapDoneModel()
}

public struct WatchLapDoneActions {
    public var tap: () -> Void = {}
    public init() {}
}

public struct WatchLapDoneScreen: View {
    let m: WatchLapDoneModel, on: WatchLapDoneActions
    public init(_ model: WatchLapDoneModel, on: WatchLapDoneActions = WatchLapDoneActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(pink: true) {
            Button(action: on.tap) {
                VStack(spacing: 2) {
                    V(L("Lap %@", m.lap)).watchInter(18, 600)
                    V(m.time).grotesk(76, line: 80, em: -0.03).lineLimit(1).fixedSize()
                    if !m.difference.isEmpty {
                        V(m.faster ? L("%@ s faster", m.difference) : L("%@ s slower", m.difference)).watchInter(18, 600)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.bare)
        }
    }
}
