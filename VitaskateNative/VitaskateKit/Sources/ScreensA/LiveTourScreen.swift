import SwiftUI
import VitaskateUI

// Ontwerp: prototype/LiveTour.dc.html, schermen/07-On-the-road.png
public struct LiveTourModel {
    /// De kaart onder de cijfers: een tussentijd die eraan komt, of de vraag om een rondje als ronden te tellen.
    public enum Prompt {
        case none
        case split(title: String, note: String)
        case loop(title: String, note: String)
    }
    public var place = "Leeuwarden, inline"
    /// Wind op de kaart; leeg laat het vakje weg.
    public var wind = L("Tailwind, %@ km/h", "14")
    public var speed = "23.4"
    public var distance = "16.2", time = "45:18", average = "21.5"
    public var prompt = Prompt.split(title: L("Next split at %@ km", "20"),
                                     note: L("Last %@ km in %@. You’re heading for %@.", "5", "14:22", "Dokkum"))
    public var paused = false
    public init() {}

    public static let sample = LiveTourModel()
    public static let sampleLoop: LiveTourModel = {
        var m = LiveTourModel()
        m.prompt = .loop(title: L("You’ve passed here twice"), note: L("This loop is %@ km. Count it as laps from now on?", "1.24"))
        return m
    }()
}

public struct LiveTourActions {
    /// De knop in de kaart met de tussentijd (in het ontwerp: laat zien wat er bij een rondje gebeurt).
    public var loopDemo: () -> Void = {}
    public var countLaps: () -> Void = {}
    public var justRide: () -> Void = {}
    public var pause: () -> Void = {}
    public var end: () -> Void = {}
    public init() {}
}

public struct LiveTourScreen: View {
    let m: LiveTourModel, on: LiveTourActions
    public init(_ model: LiveTourModel, on: LiveTourActions = LiveTourActions()) { m = model; self.on = on }

    public var body: some View {
        Screen(padding: EdgeInsets(top: 16, leading: 16, bottom: 12, trailing: 16)) {
            ZStack(alignment: .topLeading) {
                MapArt(height: 330)
                VStack(alignment: .leading, spacing: 0) {
                    V(m.place).inter(14, 600).padding(.vertical, 10).padding(.horizontal, 14)
                        .background(.surface, in: RoundedRectangle(cornerRadius: 12, style: .circular))
                    Spacer(minLength: 0)
                    if !m.wind.isEmpty {
                        HStack(spacing: 8) {
                            Icon("M3 9h11a3 3 0 1 0-3-3M3 14h15a3 3 0 1 1-3 3", size: 18)
                            V(m.wind).inter(14, 600)
                        }
                        .padding(.vertical, 10).padding(.horizontal, 14)
                        .background(.surface, in: RoundedRectangle(cornerRadius: 12, style: .circular))
                    }
                }
                .padding(16)
            }
            .frame(height: 330)
        } content: {
            SpeedBlock(speed: m.speed).padding(.horizontal, 4)

            StatGrid(columns: 3, stats: [
                Stat(T("Distance"), m.distance, T("km")), Stat(T("Time"), m.time), Stat(T("Average"), m.average, T("km/h")),
            ])
            .padding(16).card()

            switch m.prompt {
            case .none: EmptyView()
            case let .split(title, note):
                VStack(alignment: .leading, spacing: 12) {
                    promptText(title, note)
                    Button(action: on.loopDemo) { T("See what happens on a loop") }.buttonStyle(.sec)
                }
                .padding(16).card()
            case let .loop(title, note):
                VStack(alignment: .leading, spacing: 12) {
                    promptText(title, note)
                    HStack(spacing: 8) {
                        Button(action: on.countLaps) { T("Count laps") }.buttonStyle(BtnStyle(primary: true, height: 44, size: 14))
                        Button(action: on.justRide) { T("No, just ride") }.buttonStyle(.sec)
                    }
                }
                .padding(16).card()
            }
        } footer: {
            HStack(spacing: 8) {
                Button(action: on.pause) { T(m.paused ? "Resume" : "Pause") }.buttonStyle(BtnStyle(primary: true))
                Button(action: on.end) { T("End") }.buttonStyle(BtnStyle())
            }
            .padding(EdgeInsets(top: 0, leading: 16, bottom: 24, trailing: 16))
        }
    }

    private func promptText(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            V(title).inter(16, 600)
            V(note).sm().mut()
        }
    }
}

/// Het grote snelheidscijfer met "km/h" erachter.
struct SpeedBlock: View {
    let speed: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            T("Speed").lbl()
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                V(speed + " ").grotesk(72, line: 72, em: -0.02)
                T("km/h").inter(16, 600).mut()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
