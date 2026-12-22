import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchNoGps.dc.html, schermen/watch/W8-No-GPS.png
public struct WatchNoGpsModel {
    public init() {}
    public static let sample = WatchNoGpsModel()
}

public struct WatchNoGpsActions {
    public var startAnyway: () -> Void = {}
    public init() {}
}

public struct WatchNoGpsScreen: View {
    let m: WatchNoGpsModel, on: WatchNoGpsActions
    public init(_ model: WatchNoGpsModel, on: WatchNoGpsActions = WatchNoGpsActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(title: L("Long stretch")) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    // In het ontwerp staat het pictogram op een tekstregel: 24 hoog plus de ruimte onder de grondlijn.
                    Icon("M12 4 2.500 20h19z", size: 24, extra: [.path("M12 10v4M12 17h.01", stroke: .current, cap: .round, join: .round)])
                        .foregroundStyle(.summit).frame(height: Self.iconLine, alignment: .top)
                    T("Looking for GPS").watchInter(18, 600, line: 22)
                    WatchParagraph(text: L("Stand still in the open for a moment."), size: 14, line: 18).mut()
                }
                .padding(EdgeInsets(top: 10, leading: 6, bottom: 0, trailing: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Button(action: on.startAnyway) { T("Start anyway").font(WatchFont.inter(16, 600)) }.buttonStyle(WatchPillStyle())
            }
        }
    }

    static let iconLine: CGFloat = 28
}
