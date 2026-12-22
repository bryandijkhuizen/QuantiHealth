import SwiftUI
import VitaskateUI

// Ontwerp: prototype/NoLaps.dc.html, schermen/27-No-laps-found.png
public struct NoLapsModel {
    public var time = "18:42"
    /// Het aantal rondes dat de schaatser zelf invult.
    public var laps = 24
    /// Afstand en gemiddelde ronde bij dat aantal.
    public var km = "9.6", average = "46.8"
    public init() {}

    public static let sample = NoLapsModel()
}

public struct NoLapsActions {
    public var back: () -> Void = {}
    public var less: () -> Void = {}
    public var more: () -> Void = {}
    public var saveLaps: () -> Void = {}
    public var saveTimeOnly: () -> Void = {}
    public init() {}
}

public struct NoLapsScreen: View {
    let m: NoLapsModel, on: NoLapsActions
    public init(_ model: NoLapsModel, on: NoLapsActions = NoLapsActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            BackBar("Sessions", back: on.back)
        } content: {
            IntroB(title: L("We didn’t find any laps"),
                   text: L("Your time is safe: %@. Do you know how many laps you skated?", m.time)) {
                Svg(32, 32, viewBox: CGRect(x: 0, y: 0, width: 24, height: 24), [
                    .rect(2, 6, 20, 12, rx: 6, stroke: .current),
                    .path("M9 12h.01M12 12h.01M15 12h.01", stroke: .current, cap: .round, join: .round),
                ])
            }
            VStack(spacing: 16) {
                HStack(spacing: 0) {
                    step("M5 12h14", "One lap less", on.less)
                    Spacer(minLength: 0)
                    V("\(m.laps)").grotesk(72, line: 76)
                    Spacer(minLength: 0)
                    step("M12 5v14M5 12h14", "One lap more", on.more)
                }
                StatGrid([StatB("Distance", m.km, "km"), StatB("Average lap", m.average, "s")], columns: 2)
                    .padding(.top, 17).hairline(.top)
            }
            .padding(20).card()
            T("You get an average, but no separate lap times.").sm().mut().padding(.horizontal, 4)
        } footer: {
            BottomButtons {
                Button(action: on.saveLaps) { V(L("Save %@ laps", "\(m.laps)")) }.buttonStyle(.pri)
                Button(action: on.saveTimeOnly) { T("Save the time only") }.buttonStyle(.secBig)
            }
        }
    }

    private func step(_ d: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(d, size: 22, width: 2.4).foregroundStyle(.ink).frame(width: 56, height: 56).background(.raised, in: Circle())
        }
        .buttonStyle(.bare).accessibilityLabel(T(label))
    }
}
