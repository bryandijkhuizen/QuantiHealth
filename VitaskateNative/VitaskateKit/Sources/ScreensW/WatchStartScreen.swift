import SwiftUI
import VitaskateUI

// Ontwerp: prototype/WatchStart.dc.html, schermen/watch/W1-Start.png
public struct WatchStartModel {
    /// De baan waar rondjes geteld worden.
    public var place = "Elfstedenhal"
    public init() {}
    public static let sample = WatchStartModel()
}

public struct WatchStartActions {
    public var laps: () -> Void = {}
    public var tour: () -> Void = {}
    public init() {}
}

public struct WatchStartScreen: View {
    let m: WatchStartModel, on: WatchStartActions
    public init(_ model: WatchStartModel, on: WatchStartActions = WatchStartActions()) { m = model; self.on = on }

    public var body: some View {
        WatchScreen(title: "Vitaskate") {
            VStack(spacing: 6) {
                choice(T("Start laps"), V(m.place), fill: .product, ink: .onProduct, sub: .onProduct, action: on.laps)
                choice(T("Long stretch"), T("GPS, ice or inline"), fill: .raised, ink: .ink, sub: .muted, action: on.tour)
            }
            .padding(.top, 10)
        }
    }

    private func choice(_ title: Text, _ sub: Text, fill: Tok, ink: Tok, sub subTok: Tok, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                title.watchInter(18, 600).foregroundStyle(ink)
                sub.inter(13).foregroundStyle(subTok)
            }
            .lineLimit(1)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .circular))
        }
        .buttonStyle(.bare)
    }
}
