import SwiftUI
import VitaskateUI

// Ontwerp: prototype/GpsLost.dc.html, schermen/25-GPS-is-gone.png
public struct GpsLostModel {
    /// Waar zolang er geen GPS is. Onwaar: de GPS is net terug en de melding zegt hoeveel geschat is.
    public var lost = true
    public var title = L("No GPS for %@ seconds", "40")
    public var note = L("Your time keeps running. The dotted line is our estimate.")
    /// Zonder GPS is er geen snelheid: dan een streepje.
    public var speed = "–"
    public var distance = "9.8", time = "27:21", average = "21.5"
    public var paused = false
    public init() {}

    public static let sample = GpsLostModel()
    public static let sampleBack: GpsLostModel = {
        var m = GpsLostModel()
        m.lost = false; m.title = L("GPS is back"); m.note = L("About %@ km of this route is an estimate.", "0.3")
        m.speed = "22.8"; m.distance = "10.1"; m.time = "28:11"
        return m
    }()
}

public struct GpsLostActions {
    public var pause: () -> Void = {}
    public var end: () -> Void = {}
    public init() {}
}

public struct GpsLostScreen: View {
    let m: GpsLostModel, on: GpsLostActions
    public init(_ model: GpsLostModel, on: GpsLostActions = GpsLostActions()) { m = model; self.on = on }

    public var body: some View {
        Screen(padding: EdgeInsets(top: 16, leading: 16, bottom: 12, trailing: 16)) {
            MapArt(height: 270, lost: true)
        } content: {
            Notice(title: m.title, note: m.note, warning: m.lost)

            SpeedBlock(speed: m.speed).padding(EdgeInsets(top: 4, leading: 4, bottom: 0, trailing: 4))

            StatGrid(columns: 3, stats: [
                Stat(T("Distance"), m.distance, T("km")), Stat(T("Time"), m.time), Stat(T("Average"), m.average, T("km/h")),
            ])
            .padding(16).card()
        } footer: {
            HStack(spacing: 8) {
                Button(action: on.pause) { T(m.paused ? "Resume" : "Pause") }.buttonStyle(BtnStyle(primary: true))
                Button(action: on.end) { T("End") }.buttonStyle(BtnStyle())
            }
            .padding(EdgeInsets(top: 0, leading: 16, bottom: 24, trailing: 16))
        }
    }
}
