import SwiftUI
import VitaskateUI

// Ontwerp: prototype/EmptySessions.dc.html, schermen/17-Sessions-empty.png
public struct EmptySessionsModel {
    public init() {}
    public static let sample = EmptySessionsModel()
}

public struct EmptySessionsActions {
    public var start: () -> Void = {}
    public var nav: (NavTab) -> Void = { _ in }
    public init() {}
}

public struct EmptySessionsScreen: View {
    let m: EmptySessionsModel, on: EmptySessionsActions
    public init(_ model: EmptySessionsModel, on: EmptySessionsActions = EmptySessionsActions()) { m = model; self.on = on }

    public var body: some View {
        EmptyScreen(heading: "Sessions", title: L("No sessions yet"),
                    text: L("Everything you skate shows up here, on ice and on wheels."),
                    button: "Start your first session", tab: .sessions, action: on.start, nav: on.nav) {
            Icon("M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01", size: 32)
        }
    }
}
