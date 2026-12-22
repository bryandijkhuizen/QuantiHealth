import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchInterval.dc.html, schermen/watch/W7-Interval.png
public struct WatchIntervalModel {
    /// Welke herhaling loopt, en hoeveel er zijn.
    public var rep = "3", reps = "6"
    /// Waar in een snel blok, onwaar in een rustig blok.
    public var hard = true
    /// Welke ronde binnen dit blok, en hoeveel het blok er heeft.
    public var lap = "2", laps = "4"
    /// Tijd in de lopende ronde, in seconden.
    public var current = "22.7"
    /// Tijd van de vorige ronde, in seconden.
    public var last = "42.9"
    public var heart = "168"
    public init() {}
    public static let sample = WatchIntervalModel()
}

public struct WatchIntervalActions {
    public var tap: () -> Void = {}
    public init() {}
}

public struct WatchIntervalScreen: View {
    let m: WatchIntervalModel, on: WatchIntervalActions
    public init(_ model: WatchIntervalModel, on: WatchIntervalActions = WatchIntervalActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(title: L("Repeat %@ of %@", m.rep, m.reps), pink: true) {
            Button(action: on.tap) {
                VStack(alignment: .leading, spacing: 0) {
                    V(m.hard ? L("Hard, %@ of %@", m.lap, m.laps) : L("Easy, %@ of %@", m.lap, m.laps)).watchInter(20, 600, line: 24).lineLimit(1)
                    V(m.current).grotesk(76, line: 84, em: -0.03).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    WatchFooter(left: L("Last %@", m.last), heart: m.heart)
                }
                .padding(EdgeInsets(top: 8, leading: 6, bottom: 0, trailing: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .buttonStyle(.bare)
        }
    }
}
