import SwiftUI
import VitaskateUI

// Ontwerp: prototype/Settings.dc.html, schermen/15-Settings.png
public struct SettingsModel {
    public var speakTimes = true, tapOnWrist = true, hideRouteEnds = true
    /// 0 = automatisch, 1 = licht, 2 = donker
    public var appearance = 0
    /// De stand van elke toestemming, zoals "While using" of "On".
    public var location = "While using", motion = "On", health = "On"
    public var watch = "Connected"
    public var watchConnected = true
    /// Waar na de eerste tik op "Delete everything": de regel vraagt dan om nog een tik.
    public var confirmingDelete = false
    public var version = "0.2"
    /// Bovenaan: wie er schaatst (hoofdstuk 14). Nil laat de regel weg, zoals in het ontwerp van dit scherm.
    public var profile: (name: String, initials: String, photo: Image?, status: String)?
    /// Met een account wist "Delete everything" de sessies ook daar.
    public var signedIn = false
    /// De koppeling met Strava: de stand, en of nieuwe sessies vanzelf meegaan. Nil laat de regels weg, zoals in het ontwerp.
    public var strava: (status: String, connected: Bool, auto: Bool)?
    public init() {}
    public static let sample = SettingsModel()
}

public struct SettingsActions {
    public var back: () -> Void = {}
    public var profile: () -> Void = {}
    public var speakTimes: (Bool) -> Void = { _ in }
    public var tapOnWrist: (Bool) -> Void = { _ in }
    public var hideRouteEnds: (Bool) -> Void = { _ in }
    public var appearance: (Int) -> Void = { _ in }
    public var location: () -> Void = {}
    public var motion: () -> Void = {}
    public var health: () -> Void = {}
    public var skates: () -> Void = {}
    public var rinks: () -> Void = {}
    public var export: () -> Void = {}
    public var strava: () -> Void = {}
    public var stravaAuto: (Bool) -> Void = { _ in }
    /// Eerste tik vraagt om bevestiging, de tweede wist alles.
    public var delete: () -> Void = {}
    public var keep: () -> Void = {}
    public init() {}
}

public struct SettingsScreen: View {
    let m: SettingsModel, on: SettingsActions
    @Environment(\.vsStatic) private var isStatic
    public init(_ model: SettingsModel, on: SettingsActions = SettingsActions()) { m = model; self.on = on }

    public var body: some View {
        Screen {
            VStack(alignment: .leading, spacing: 0) {
                BackBar("Skate", back: on.back)
                T("Settings").grotesk(40, line: 44).accessibilityAddTraits(.isHeader)
                    .padding(EdgeInsets(top: 4, leading: 20, bottom: 0, trailing: 20))
            }
        } content: {
            if let p = m.profile {
                Button(action: on.profile) {
                    HStack(spacing: 12) {
                        Avatar(initials: p.initials, photo: p.photo, size: 48)
                        TitledRow(p.name.isEmpty ? T("Your profile") : V(p.name), V(p.status)) { Chevron() }
                    }
                    .padding(16).card()
                }
                .buttonStyle(.bare)
            }

            group("While you skate") {
                toggle("Speak my times", "Through your headphones", m.speakTimes, on.speakTimes, border: false)
                toggle("Tap on my wrist", "After every lap and split", m.tapOnWrist, on.tapOnWrist)
                toggle("Hide where routes start and end", "First and last 300 m, when shared", m.hideRouteEnds, on.hideRouteEnds)
            }

            VStack(alignment: .leading, spacing: 12) {
                T("Appearance").lbl()
                Seg([L("Automatic"), L("Light"), L("Dark")], selection: Binding(get: { m.appearance }, set: on.appearance), label: L("Appearance"))
            }
            .padding(16).card()

            group("Permissions") {
                link(on.location, border: false) { TitledRow(T("Location"), T("Routes and outdoor laps")) { V(m.location).sm().mut() } }
                link(on.motion) { TitledRow(T("Motion"), T("Counts corners indoors")) { V(m.motion).sm().mut() } }
                link(on.health) { TitledRow(T("Apple Health"), T("Heart rate and sessions")) { V(m.health).sm().mut() } }
            }

            group("Devices and gear") {
                TitledRow(T("Apple Watch"), V(m.watch)) {
                    if m.watchConnected { Icon("m5 12.500 4.500 4.500L19 7.500", size: 20, width: 2.4).foregroundStyle(.success).offset(y: -1.75) } // staat in het ontwerp op de grondlijn van een regel
                }
                .row(border: false)
                .accessibilityElement(children: .combine)
                link(on.skates) { TitledRow(T("Your skates")) { Icon("m9 5 7 7-7 7", size: 18) } }
                link(on.rinks) { TitledRow(T("Rinks and routes")) { Icon("m9 5 7 7-7 7", size: 18) } }
            }

            if let s = m.strava {
                group("Strava") {
                    link(on.strava, border: false) { TitledRow(T(s.connected ? "Connected to Strava" : "Connect to Strava"), V(s.status)) { Icon("m9 5 7 7-7 7", size: 18) } }
                    if s.connected { toggle("Send new sessions", "With the route and your laps", s.auto, on.stravaAuto) }
                }
            }

            group("Your data") {
                link(on.export, border: false) { TitledRow(T("Export everything"), T("All sessions and laps in one file")) }
                link(on.delete) {
                    TitledRow(T(m.confirmingDelete ? "Tap again to delete" : "Delete everything").foregroundStyle(Tok.danger),
                              T(m.confirmingDelete ? "This can’t be undone. Apple Health keeps its copy." : (m.signedIn ? "From this iPhone, your Watch and your account" : "From this iPhone and your Watch")))
                }
                if m.confirmingDelete {
                    Button(action: on.keep) { T("Keep my data") }.buttonStyle(.sec).padding(.bottom, 12)
                }
            }

            if !isStatic { about }
        } footer: {
            // In het ontwerp staat deze regel onderaan het scherm; in de app scrolt hij mee als laatste regel.
            if isStatic { about.padding(.bottom, 24) }
        }
    }

    private var about: some View { QuantivitaLine(text: V(L("Vitaskate %@, a product by Quantivita", m.version))) }

    private func group<C: View>(_ title: String, @ViewBuilder rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            T(title).lbl().padding(.top, 12)
            rows()
        }
        .padding(.horizontal, 16).padding(.vertical, 4).card()
    }

    private func link<C: View>(_ action: @escaping () -> Void, border: Bool = true, @ViewBuilder label: () -> C) -> some View {
        Button(action: action) { label().row(border: border) }.buttonStyle(.bare)
    }

    private func toggle(_ title: String, _ sub: String, _ isOn: Bool, _ set: @escaping (Bool) -> Void, border: Bool = true) -> some View {
        Button { set(!isOn) } label: {
            TitledRow(T(title), T(sub)) {
                Circle().fill(isOn ? Tok.onProduct : Tok.muted).frame(width: 26, height: 26)
                    .padding(3).frame(width: 52, height: 32, alignment: isOn ? .trailing : .leading)
                    .background(isOn ? Tok.product : Tok.raised, in: Capsule())
            }
            .row(border: border, minHeight: 68)
        }
        .buttonStyle(.bare)
        .accessibilityAddTraits(.isToggle).accessibilityValue(T(isOn ? "On" : "Off"))
    }
}
