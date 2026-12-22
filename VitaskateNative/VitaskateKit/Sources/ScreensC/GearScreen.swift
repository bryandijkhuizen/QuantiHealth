import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Gear.dc.html, schermen/12-Your-skates.png
public struct GearModel {
    public struct Skates {
        public var name: String
        /// Rechts van de naam: "Ice" of de wielmaat.
        public var kind: String
        public var km: String
        /// Achter het getal: "km since sharpening".
        public var since: String
        /// Deel van de afstand tot de herinnering, 0...1.
        public var progress: Double
        public var note: String
        /// Tekst op de knop: "Sharpened today", of "Undo" vlak nadat erop getikt is.
        public var button: String
        public init(name: String, kind: String, km: String, since: String, progress: Double, note: String, button: String) {
            self.name = name; self.kind = kind; self.km = km; self.since = since
            self.progress = progress; self.note = note; self.button = button
        }
    }
    public var skates: [Skates] = [
        Skates(name: "Clap skates", kind: "Ice", km: "72", since: "km since sharpening", progress: 0.9,
               note: "Reminder at 80 km. 8 km to go.", button: "Sharpened today"),
        Skates(name: "Inline skates", kind: "4 × 110 mm", km: "112", since: "km since rotating the wheels", progress: 0.75,
               note: "Reminder at 150 km. 412 km on this set of wheels.", button: "Wheels rotated today"),
    ]
    public init() {}
    public static let sample = GearModel()
}

public struct GearActions {
    public var back: () -> Void = {}
    public var add: () -> Void = {}
    /// De knop onder een paar schaatsen: onderhoud gedaan (of ongedaan maken).
    public var maintained: (Int) -> Void = { _ in }
    public init() {}
}

public struct GearScreen: View {
    let m: GearModel, on: GearActions
    public init(_ model: GearModel, on: GearActions = GearActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            VStack(alignment: .leading, spacing: 0) {
                BackBar("Skate", back: on.back) {
                    Button(action: on.add) { PlusIcon() }.buttonStyle(.rnd).accessibilityLabel(T("Add skates"))
                }
                VStack(alignment: .leading, spacing: 4) {
                    T("Your skates").grotesk(28, line: 34).accessibilityAddTraits(.isHeader)
                    T("Every session adds its kilometres here.").sm().mut()
                }
                .padding(EdgeInsets(top: 4, leading: 20, bottom: 0, trailing: 20))
            }
        } content: {
            ForEach(m.skates.indices, id: \.self) { i in
                let s = m.skates[i]
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        V(s.name).grotesk(20, line: 26).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        V(s.kind).sm().mut()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        V(s.km).grotesk(40, line: 44)
                        V(s.since).sm().mut()
                    }
                    GeometryReader { g in
                        Capsule().fill(.productData).frame(width: g.size.width * max(0, min(1, s.progress)))
                    }
                    .frame(height: 8).background(.raised, in: Capsule()).clipShape(Capsule())
                    .accessibilityHidden(true)
                    WrappedSm(s.note).mut()
                    Button { on.maintained(i) } label: { V(s.button) }.buttonStyle(.sec)
                }
                .padding(20).card()
            }
            T("You choose the reminder distance yourself.").sm().mut().padding(.horizontal, 4)
        }
    }
}
