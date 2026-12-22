import SwiftUI
import VitaskateUI

// Ontwerp: prototype/EmptyRinks.dc.html, schermen/19-Rinks-empty.png
public struct EmptyRinksModel {
    public init() {}
    public static let sample = EmptyRinksModel()
}

public struct EmptyRinksActions {
    public var add: () -> Void = {}
    public var nav: (NavTab) -> Void = { _ in }
    public init() {}
}

public struct EmptyRinksScreen: View {
    let m: EmptyRinksModel, on: EmptyRinksActions
    public init(_ model: EmptyRinksModel, on: EmptyRinksActions = EmptyRinksActions()) { m = model; self.on = on }

    public var body: some View {
        EmptyScreen(heading: "Rinks", title: L("No rinks yet"),
                    text: L("Save your rink once and laps count by themselves from then on."),
                    button: "Add a rink", tab: .rinks, action: on.add, nav: on.nav) {
            Svg(32, 32, viewBox: CGRect(x: 0, y: 0, width: 24, height: 24),
                [.rect(2, 6, 20, 12, rx: 6, stroke: .current), .path("M14 15v6", stroke: .current, cap: .round)])
        }
    }
}
