import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchWaiting.dc.html, schermen/watch/W9-Waiting-for-iPhone.png
public struct WatchWaitingModel {
    public var laps = "25"
    public init() {}
    public static let sample = WatchWaitingModel()
}

public struct WatchWaitingActions {
    public var done: () -> Void = {}
    public init() {}
}

public struct WatchWaitingScreen: View {
    let m: WatchWaitingModel, on: WatchWaitingActions
    public init(_ model: WatchWaitingModel, on: WatchWaitingActions = WatchWaitingActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(title: L("Saved")) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    V(L("%@ laps", m.laps)).grotesk(40, line: 44).lineLimit(1)
                    T("Safe on your Watch").watchInter(16, line: 22).padding(.top, 4)
                    WatchParagraph(text: L("Goes to your iPhone when it’s nearby."), size: 14, line: 18).mut().padding(.top, 8)
                }
                .padding(EdgeInsets(top: 8, leading: 6, bottom: 0, trailing: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Button(action: on.done) { T("Done").font(WatchFont.inter(16, 600)) }.buttonStyle(WatchPillStyle())
            }
        }
    }
}
