import SwiftUI
import VitaskateUI

// Ontwerp: prototype/NoLocation.dc.html, schermen/22-Location-is-off.png
public struct NoLocationModel {
    public init() {}
    public static let sample = NoLocationModel()
}

public struct NoLocationActions {
    public var back: () -> Void = {}
    public var openSettings: () -> Void = {}
    public var timeOnly: () -> Void = {}
    public init() {}
}

public struct NoLocationScreen: View {
    let m: NoLocationModel, on: NoLocationActions
    public init(_ model: NoLocationModel, on: NoLocationActions = NoLocationActions()) { m = model; self.on = on }

    public var body: some View {
        PermissionScreen(
            title: "Location is off",
            text: "Without it we can’t draw your route or measure speed and distance.",
            rows: [("Laps on an indoor rink", true), ("Time and heart rate", true),
                   ("Outdoor laps with GPS", false), ("Route, speed and distance", false)],
            note: "We only use your location while you record. It stays on your iPhone.",
            second: "Record time only", back: on.back, openSettings: on.openSettings, other: on.timeOnly
        ) {
            Icon("M12 21s7-6.200 7-11.500a7 7 0 0 0-14 0C5 14.800 12 21 12 21z", size: 32,
                 extra: [.path("M4 4l16 16", stroke: .current, cap: .round)])
        }
    }
}
