import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchSaved.dc.html, schermen/watch/W6-Saved.png
public struct WatchSavedModel {
    public var laps = "25"
    public var km = "10.0"
    public var time = "19:15"
    public init() {}
    public static let sample = WatchSavedModel()
}

public struct WatchSavedActions {
    public var done: () -> Void = {}
    public init() {}
}

public struct WatchSavedScreen: View {
    let m: WatchSavedModel, on: WatchSavedActions
    public init(_ model: WatchSavedModel, on: WatchSavedActions = WatchSavedActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(title: L("Saved")) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    V(L("%@ laps", m.laps)).grotesk(40, line: 44).lineLimit(1)
                    V(L("%@ km in %@", m.km, m.time)).watchInter(16, line: 22).padding(.top, 4)
                    WatchParagraph(text: L("See every lap on your iPhone."), size: 14, line: 18).mut().padding(.top, 8)
                }
                .padding(EdgeInsets(top: 8, leading: 6, bottom: 0, trailing: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Button(action: on.done) { T("Done").font(WatchFont.inter(16, 600)) }.buttonStyle(WatchPillStyle())
            }
        }
    }
}
