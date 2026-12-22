import SwiftUI
import VitaskateUI

// Ontwerp: prototype/ShortSession.dc.html, schermen/28-Very-short-session.png
public struct ShortSessionModel {
    /// De hele uitleg onder de kop, al vertaald.
    public var text = L("You recorded %@ seconds and no full lap. Maybe you tapped by accident.", "42")
    public var stats = [StatB("Time", "0:42"), StatB("Distance", "0.2", "km")]
    public init() {}

    public static let sample = ShortSessionModel()
}

public struct ShortSessionActions {
    public var goOn: () -> Void = {}
    public var keep: () -> Void = {}
    public var delete: () -> Void = {}
    public init() {}
}

public struct ShortSessionScreen: View {
    let m: ShortSessionModel, on: ShortSessionActions
    public init(_ model: ShortSessionModel, on: ShortSessionActions = ShortSessionActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            Color.clear.frame(height: 60)
        } content: {
            IntroB(title: L("Keep this one?"), text: m.text) {
                Icon("M12 9v4M9 2h6", size: 32, extra: [.circle(12, 13, r: 8, stroke: .current)])
            }
            StatGrid(m.stats, columns: 2).padding(20).card()
        } footer: {
            BottomButtons {
                Button(action: on.goOn) { T("Go on skating") }.buttonStyle(.pri)
                Button(action: on.keep) { T("Keep it") }.buttonStyle(.secBig)
                Button(action: on.delete) { T("Delete") }.buttonStyle(.dangerText)
            }
        }
    }
}
