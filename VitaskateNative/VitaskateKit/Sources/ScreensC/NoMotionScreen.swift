import SwiftUI
import VitaskateUI

// Ontwerp: prototype/NoMotion.dc.html, schermen/23-Motion-is-off.png
public struct NoMotionModel {
    public init() {}
    public static let sample = NoMotionModel()
}

public struct NoMotionActions {
    public var back: () -> Void = {}
    public var openSettings: () -> Void = {}
    public var countMyself: () -> Void = {}
    public init() {}
}

public struct NoMotionScreen: View {
    let m: NoMotionModel, on: NoMotionActions
    public init(_ model: NoMotionModel, on: NoMotionActions = NoMotionActions()) { m = model; self.on = on }

    public var body: some View {
        PermissionScreen(
            title: "Motion is off",
            text: "Indoors we count your corners. For that we need the motion sensor.",
            rows: [("Outdoor laps with GPS", true), ("Long stretches", true),
                   ("Counting laps indoors", false), ("Strokes per lap", false)],
            note: nil,
            second: "Count laps myself", back: on.back, openSettings: on.openSettings, other: on.countMyself
        ) {
            Icon("M4 12h3l3-7 4 14 3-7h3", size: 32)
        }
    }
}
