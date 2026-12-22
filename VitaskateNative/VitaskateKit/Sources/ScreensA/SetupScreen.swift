import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Setup.dc.html, schermen/02-New-session.png
public struct SetupModel {
    public struct Kind {
        public var name: String, note: String
        public init(_ name: String, _ note: String) { self.name = name; self.note = note }
    }
    /// 0 = ijs, 1 = inline
    public var sport = 0
    public var kinds = [
        Kind(L("Laps on a rink"), L("Ice or inline, indoor or outdoor")),
        Kind(L("Long stretch"), L("From A to B, GPS all the way")),
        Kind(L("Fixed distance"), L("Stops the clock for you")),
        Kind(L("Intervals"), L("Laps on, laps easy")),
    ]
    /// Welke soort sessie gekozen is (plek in `kinds`).
    public var kind = 0
    /// De instelling bij de gekozen soort: naam, waarde en uitleg. Min en plus veranderen de waarde.
    public var stepLabel = L("Lap goal")
    public var stepValue = L("%@ laps", "25")
    public var stepNote = L("You keep skating as long as you like. The goal is only a signal.")
    /// 0 = Apple Watch, 1 = iPhone
    public var device = 0
    public var deviceNote = L("Heart rate and laps from your wrist. Leave your iPhone in your bag if you want.")
    public var voice = true
    public var voiceNote = L("Through your headphones, after each split")
    public init() {}

    public static let sample = SetupModel()
}

public struct SetupActions {
    public var close: () -> Void = {}
    public var pickSport: (Int) -> Void = { _ in }
    public var pickKind: (Int) -> Void = { _ in }
    public var less: () -> Void = {}
    public var more: () -> Void = {}
    public var pickDevice: (Int) -> Void = { _ in }
    public var toggleVoice: () -> Void = {}
    public var start: () -> Void = {}
    public init() {}
}

public struct SetupScreen: View {
    let m: SetupModel, on: SetupActions
    public init(_ model: SetupModel, on: SetupActions = SetupActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            HStack(spacing: 0) {
                T("New session").grotesk(40, line: 44)
                Spacer(minLength: 0)
                Button(action: on.close) { Icon("M6 6l12 12M18 6 6 18", size: 20) }
                    .buttonStyle(.rnd).accessibilityLabel(T("Close screen"))
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 20))
        } content: {
            Seg([L("Ice"), L("Inline")], selection: Binding(get: { m.sport }, set: on.pickSport), label: L("Discipline"))

            VStack(spacing: 0) {
                ForEach(m.kinds.indices, id: \.self) { i in
                    Button { on.pickKind(i) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                V(m.kinds[i].name).inter(16, 600)
                                V(m.kinds[i].note).sm().mut()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if i == m.kind {
                                Icon("m5 12.500 4.500 4.500L19 7.500", size: 18, width: 2.6).foregroundStyle(.onProduct)
                                    .frame(width: 28, height: 28).background(.product, in: Circle())
                            }
                        }
                        .row(border: i > 0, minHeight: 68)
                    }
                    .buttonStyle(.bare).accessibilityAddTraits(i == m.kind ? .isSelected : [])
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 16).card()

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        V(m.stepLabel).lbl()
                        V(m.stepValue).grotesk(24, line: 32)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    Button(action: on.less) { Icon("M5 12h14", size: 18, width: 2.4) }
                        .buttonStyle(.rnd).accessibilityLabel(T("Less"))
                    Button(action: on.more) { Icon("M12 5v14M5 12h14", size: 18, width: 2.4) }
                        .buttonStyle(.rnd).accessibilityLabel(T("More"))
                }
                V(m.stepNote).sm().mut()
            }
            .padding(16).card()

            VStack(alignment: .leading, spacing: 12) {
                T("Record with").grotesk(20, line: 26)
                Seg([L("Apple Watch"), L("iPhone")], selection: Binding(get: { m.device }, set: on.pickDevice), label: L("Record with"))
                V(m.deviceNote).sm().mut().frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
            }
            .padding(16).card()

            Button(action: on.toggleVoice) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        T("Speak my times").inter(16, 600)
                        WrappedSm(m.voiceNote).mut()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Circle().fill(m.voice ? Tok.onProduct : Tok.muted).frame(width: 26, height: 26)
                        .padding(3).frame(width: 52, height: 32, alignment: m.voice ? .trailing : .leading)
                        .background(m.voice ? Tok.product : Tok.raised, in: Capsule())
                }
                .padding(.vertical, 4).frame(minHeight: 52)
            }
            .buttonStyle(.bare).accessibilityAddTraits(m.voice ? .isSelected : [])
            .padding(.vertical, 8).padding(.horizontal, 16).card()

            Button(action: on.start) { T("Start") }.buttonStyle(.pri)
        }
    }
}
