import SwiftUI
import VitaskateUI

// Ontwerp: prototype/FixLaps.dc.html, schermen/06-Check-your-laps.png
public struct FixLapsModel {
    public enum Tone { case plain, good, warn }
    public struct Row {
        public var n: String, time: String, note: String, tone: Tone
        /// Waar als bij deze ronde de vraag "splitsen of pauze" staat.
        public var ask: Bool
        public init(_ n: String, _ time: String, _ note: String = "", _ tone: Tone = .plain, ask: Bool = false) {
            self.n = n; self.time = time; self.note = note; self.tone = tone; self.ask = ask
        }
    }
    public var rows = [
        Row("12", "46.1"), Row("13", "45.9"),
        Row("14", "92.4", L("Looks like two laps"), .warn, ask: true),
        Row("15", "45.8"), Row("16", "45.1"), Row("17", "43.8", L("Fastest"), .good),
    ]
    public var status = L("%@ laps, %@ km. One lap needs a look.", "24", "9.6")
    /// Waar nadat er iets veranderd is: dan staat er een knop om het terug te draaien.
    public var canUndo = false
    public init() {}

    public static let sample = FixLapsModel()
}

public struct FixLapsActions {
    public var back: () -> Void = {}
    public var split: () -> Void = {}
    public var keep: () -> Void = {}
    public var undo: () -> Void = {}
    public var done: () -> Void = {}
    public init() {}
}

public struct FixLapsScreen: View {
    let m: FixLapsModel, on: FixLapsActions
    public init(_ model: FixLapsModel, on: FixLapsActions = FixLapsActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            BackHeader(back: T("Session"), title: T("Check your laps"),
                       note: T("We only change your laps when you say so."), action: on.back)
        } content: {
            VStack(spacing: 0) {
                ForEach(m.rows.indices, id: \.self) { i in
                    let r = m.rows[i]
                    VStack(spacing: 10) {
                        HStack(spacing: 12) {
                            V(L("Lap %@", r.n)).inter(14).mut().frame(width: 56, alignment: .leading)
                            V(r.time + " s").grotesk(20).frame(maxWidth: .infinity, alignment: .leading)
                            if !r.note.isEmpty {
                                V(r.note).sm(600).lineLimit(1).fixedSize().foregroundStyle(r.tone == .good ? Tok.success : r.tone == .warn ? Tok.summit : Tok.muted)
                            }
                        }
                        .frame(minHeight: 36)
                        .accessibilityElement(children: .combine)
                        if r.ask {
                            HStack(spacing: 8) {
                                Button(action: on.split) { T("Split in two") }.buttonStyle(BtnStyle(primary: true, height: 44, size: 14))
                                Button(action: on.keep) { T("I took a break") }.buttonStyle(.sec)
                            }
                        }
                    }
                    .padding(.vertical, 10).padding(.top, i > 0 ? 1 : 0)
                    .hairline(.top, i > 0 ? .line : .clear)
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 16).card()

            V(m.status).sm().mut().padding(.horizontal, 4)
        } footer: {
            VStack(spacing: 8) {
                if m.canUndo { Button(action: on.undo) { T("Undo") }.buttonStyle(.sec) }
                Button(action: on.done) { T("Done") }.buttonStyle(.pri)
            }
            .padding(EdgeInsets(top: 0, leading: 16, bottom: 24, trailing: 16))
        }
    }
}
