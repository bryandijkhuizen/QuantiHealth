import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchControls.dc.html, schermen/watch/W4-Controls.png
public struct WatchControlsModel {
    public init() {}
    public static let sample = WatchControlsModel()
}

public struct WatchControlsActions {
    public var resume: () -> Void = {}
    public var end: () -> Void = {}
    public var addLap: () -> Void = {}
    public var lock: () -> Void = {}
    public init() {}
}

public struct WatchControlsScreen: View {
    let m: WatchControlsModel, on: WatchControlsActions
    public init(_ model: WatchControlsModel, on: WatchControlsActions = WatchControlsActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(title: L("Paused")) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    tile("Resume", primary: true, action: on.resume) { Icon("M7 4.500v15l13-7.500z", size: 24, filled: true) }
                    tile("End", action: on.end) {
                        Svg(24, 24, [.rect(6, 6, 12, 12, rx: 2, stroke: .current)])
                    }
                }
                HStack(spacing: 6) {
                    tile("Add lap", action: on.addLap) { Icon("M12 5v14M5 12h14", size: 24) }
                    tile("Lock", action: on.lock) { Icon("M12 4s6 6 6 10.500a6 6 0 0 1-12 0C6 10 12 4 12 4z", size: 24) }
                }
            }
            .padding(.top, 10)
        }
    }

    private func tile<I: View>(_ title: String, primary: Bool = false, action: @escaping () -> Void, @ViewBuilder icon: () -> I) -> some View {
        Button(action: action) {
            VStack(spacing: 4) { icon(); T(title).inter(14, 600).lineLimit(1) }
                .foregroundStyle(primary ? Tok.onProduct : Tok.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(primary ? Tok.product : Tok.raised, in: RoundedRectangle(cornerRadius: 16, style: .circular))
        }
        .buttonStyle(.bare)
    }
}
