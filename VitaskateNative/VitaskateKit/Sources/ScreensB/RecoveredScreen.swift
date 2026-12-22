import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Recovered.dc.html, schermen/29-Session-recovered.png
public struct RecoveredModel {
    /// Het tijdstip waarop de app stopte.
    public var stoppedAt = "20:17"
    public var stats = [StatB("Laps", "14"), StatB("Distance", "5.6", "km"), StatB("Time", "10:48")]
    public var place = "Elfstedenhal", startedAt = "20:05"
    public init() {}

    public static let sample = RecoveredModel()
}

public struct RecoveredActions {
    public var goOn: () -> Void = {}
    public var saveAndStop: () -> Void = {}
    public var delete: () -> Void = {}
    public init() {}
}

public struct RecoveredScreen: View {
    let m: RecoveredModel, on: RecoveredActions
    public init(_ model: RecoveredModel, on: RecoveredActions = RecoveredActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            Color.clear.frame(height: 60)
        } content: {
            IntroB(title: L("Your session is safe"),
                   text: L("The app stopped at %@. We kept everything up to that moment.", m.stoppedAt)) {
                Icon("M4 12a8 8 0 1 0 2.500-5.800M4 4v5h5", size: 32)
            }
            VStack(alignment: .leading, spacing: 16) {
                StatGrid(m.stats, columns: 3)
                V(L("%@, started at %@", m.place, m.startedAt)).sm().mut()
            }
            .padding(20).card()
        } footer: {
            BottomButtons {
                Button(action: on.goOn) { T("Go on skating") }.buttonStyle(.pri)
                Button(action: on.saveAndStop) { T("Save and stop") }.buttonStyle(.secBig)
                Button(action: on.delete) { T("Delete") }.buttonStyle(.dangerText)
            }
        }
    }
}
