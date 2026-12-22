import SwiftUI
import VitaskateUI

// Ontwerp: prototype/EmptyProgress.dc.html, schermen/18-Progress-empty.png
public struct EmptyProgressModel {
    /// Hoeveel sessies nog nodig zijn voor er een grafiek is, als kop.
    public var title = "Two sessions to go"
    public var text = "After three sessions you see your average lap and speed over time. You have one now."
    public init() {}
    public static let sample = EmptyProgressModel()
}

public struct EmptyProgressActions {
    public var start: () -> Void = {}
    public var nav: (NavTab) -> Void = { _ in }
    public init() {}
}

public struct EmptyProgressScreen: View {
    let m: EmptyProgressModel, on: EmptyProgressActions
    public init(_ model: EmptyProgressModel, on: EmptyProgressActions = EmptyProgressActions()) { m = model; self.on = on }

    public var body: some View {
        EmptyScreen(heading: "Progress", title: m.title, text: m.text,
                    button: "Start a session", tab: .progress, action: on.start, nav: on.nav) {
            Icon("M3 17l6-6 4 4 8-9M15 6h6v6", size: 32)
        }
    }
}
