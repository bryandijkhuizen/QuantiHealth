import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchLost.dc.html, schermen/26-Watch-is-gone.png
public struct WatchLostModel {
    public var place = "Elfstedenhal"
    /// Het laatste dat de iPhone van de Watch hoorde: welke ronde en hoe laat.
    public var lastSeen = L("Lap %@", "14"), at = "20:17"
    public var time = "10:48", km = "5.6"
    public init() {}

    public static let sample = WatchLostModel()
}

public struct WatchLostActions {
    public var usePhone: () -> Void = {}
    public var find: () -> Void = {}
    public var end: () -> Void = {}
    public init() {}
}

public struct WatchLostScreen: View {
    let m: WatchLostModel, on: WatchLostActions
    public init(_ model: WatchLostModel, on: WatchLostActions = WatchLostActions()) { m = model; self.on = on }

    public var body: some View {
        Screen(padding: EdgeInsets(top: 16, leading: 16, bottom: 12, trailing: 16)) {
            HStack(spacing: 0) {
                V(m.place).inter(16, 600)
                Spacer(minLength: 8)
                T("Watch not connected").sm().mut()
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            Notice(title: L("Your Watch keeps recording"),
                   note: L("We lost contact, but nothing is lost. It sends your laps when it’s near your iPhone again."))

            StatGrid(columns: 2, stats: [
                Stat(T("Last seen"), m.lastSeen), Stat(T("At"), m.at),
                Stat(T("Time"), m.time), Stat(T("Distance"), m.km, T("km")),
            ])
            .padding(20).card()

            VStack(alignment: .leading, spacing: 12) {
                T("Is your Watch empty or off?").inter(16, 600)
                T("Go on with your iPhone. We join both parts into one session.").sm().mut()
                Button(action: on.usePhone) { T("Go on with iPhone") }.buttonStyle(.sec)
            }
            .padding(16).card()
        } footer: {
            VStack(spacing: 8) {
                Button(action: on.find) { T("Look for my Watch") }.buttonStyle(.pri)
                Button(action: on.end) { T("End session") }.buttonStyle(BtnStyle(height: 52))
            }
            .padding(EdgeInsets(top: 0, leading: 16, bottom: 24, trailing: 16))
        }
    }
}
