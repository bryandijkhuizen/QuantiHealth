import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchLap.dc.html, schermen/watch/W2-Laps.png
public struct WatchLapModel {
    /// Nummer van de ronde die nu loopt.
    public var lap = "12"
    /// Tijd in de lopende ronde, in seconden.
    public var current = "31.4"
    /// Tijd van de vorige ronde, in seconden.
    public var last = "46.6"
    /// Waar als de vorige rondetijd een schatting is.
    public var lastIsEstimate = true
    public var km = "4.4"
    public var heart = "152"
    public init() {}
    public static let sample = WatchLapModel()
}

public struct WatchLapActions {
    /// Tik op het scherm.
    public var tap: () -> Void = {}
    public init() {}
}

public struct WatchLapScreen: View {
    let m: WatchLapModel, on: WatchLapActions
    public init(_ model: WatchLapModel, on: WatchLapActions = WatchLapActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(title: L("Lap %@", m.lap)) {
            Button(action: on.tap) {
                VStack(alignment: .leading, spacing: 0) {
                    V(m.current).grotesk(72, line: 76, em: -0.03).lineLimit(1).fixedSize()
                    T(m.lastIsEstimate ? "Last lap, estimate" : "Last lap").inter(14).mut()
                    V(m.last).grotesk(32, line: 36)
                    Spacer(minLength: 0)
                    WatchFooter(left: L("%@ km", m.km), heart: m.heart)
                }
                .padding(EdgeInsets(top: 4, leading: 6, bottom: 0, trailing: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .buttonStyle(.bare)
        }
    }
}
