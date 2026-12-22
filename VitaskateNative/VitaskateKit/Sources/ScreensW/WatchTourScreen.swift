import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchTour.dc.html, schermen/watch/W5-Long-stretch.png
public struct WatchTourModel {
    /// Snelheid nu, in km/h.
    public var speed = "23.4"
    public var km = "16.2"
    /// Verstreken tijd.
    public var time = "45:18"
    public var heart = "148"
    public init() {}
    public static let sample = WatchTourModel()
}

public struct WatchTourActions {
    public var tap: () -> Void = {}
    public init() {}
}

public struct WatchTourScreen: View {
    let m: WatchTourModel, on: WatchTourActions
    public init(_ model: WatchTourModel, on: WatchTourActions = WatchTourActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(title: L("Long stretch")) {
            Button(action: on.tap) {
                VStack(alignment: .leading, spacing: 0) {
                    V(m.speed).grotesk(68, line: 72, em: -0.03).lineLimit(1).fixedSize()
                    T("km/h").inter(14).mut()
                    V(L("%@ km", m.km)).grotesk(32, line: 40).lineLimit(1).padding(.top, 4)
                    Spacer(minLength: 0)
                    WatchFooter(left: m.time, heart: m.heart)
                }
                .padding(EdgeInsets(top: 4, leading: 6, bottom: 0, trailing: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .buttonStyle(.bare)
        }
    }
}
